module AppLink
  # "No se puede preparar → ofrecer un cambio" en pedidos de la app (Diego, 2026-12-10).
  #
  # 1. La barra marca qué falta: solo una opción de una línea (ej. Leche: Avena) o la
  #    bebida completa, y por qué. Esa línea se quita del pedido y sus insumos
  #    regresan al stock (no se preparó).
  # 2. En la app el cliente elige otra opción del mismo grupo (otra leche) o, si falta
  #    la bebida, otra del menú. Entra como línea nueva al mismo precio (no se cobra ni
  #    se devuelve diferencia) y el pedido vuelve a "Nuevos" con timbre.
  # 3. Si dice que no, se le devuelve el dinero (a su saldo o a su tarjeta, él elige) y
  #    la app le regala una bebida. Si no contesta a tiempo (la app da 10 minutos), solo se le devuelve.
  module Swap
    class Error < StandardError; end

    # Unos segundos de gracia por si el cliente eligió justo al final.
    GRACE = 30.seconds
    # Por si la app no manda la hora límite (manda swap_deadline; hoy son 10 minutos).
    DEFAULT_WAIT = 10.minutes

    module_function

    # option: una OrderItemOptionChoice de esa línea si falta solo esa opción (ej. Leche: Avena);
    # nil si falta la bebida completa.
    def offer!(order, item:, reason:, user:, option: nil)
      raise Error, "Ese pedido no es de la app." unless order.from_app?
      unless %w[received preparing].include?(order.app_status)
        raise Error, "Solo se puede ofrecer un cambio antes de que el pedido esté listo."
      end
      reason = reason.to_s.strip
      raise Error, "Escribe el motivo (lo ve el cliente)." if reason.length < Order::REFUND_REASON_MIN
      raise Error, "Esa línea no es de este pedido." unless item.order_id == order.id
      app_group, app_choice = option && Menu.app_option_for(option)
      raise Error, "La app no conoce la opción #{option.label}. Marca \"La bebida completa\"." if option && !app_group

      remote_item = item.app_item_id || remote_item_by_position(order, item)
      raise Error, "No encontré esa bebida en la app. Usa \"Devolver el dinero\"." unless remote_item

      response = Client.orders("offer_swap", order_id: order.app_order_id, item_id: remote_item, reason: reason,
                                             group: app_group, choice: app_choice)
      raise Error, offer_error(response) unless response["ok"]

      deadline = Time.zone.parse(response["deadline"].to_s) rescue nil
      Order.transaction do
        quantity = item.quantity.to_i
        swap = {
          "remote_item_id" => remote_item, "name" => item.product.name, "quantity" => quantity,
          "unit_price" => (item.line_total.to_d / [ quantity, 1 ].max).round(2).to_s,
          "reason" => reason, "offered_at" => Time.current.iso8601
        }
        # La app lo trata como bebida completa si no reconoce la opción en su menú.
        if option && response["group"].present?
          swap.merge!("group" => response["group"], "choice" => response["choice"],
                      "option_group" => option.option_group_name, "option_choice" => option.choice_name)
        end
        order.return_inventory_for!(item, user: user, note: "Cambio ofrecido en pedido de la app ##{order.app_order_number}: #{reason}")
        InventoryMovement.where(order_item_id: item.id).update_all(order_item_id: nil)
        item.destroy!
        order.recalc_total!
        order.update!(app_status: Order::APP_SWAP_STATUS, app_status_pending: nil, app_swap: swap,
                      app_swap_deadline: deadline || DEFAULT_WAIT.from_now)
      end
      order
    rescue Client::Error => e
      raise Error, "#{e.message} No se ofreció el cambio; intenta otra vez."
    end

    # Lo llama el Importer en cada vuelta con la bandeja de la app.
    def reconcile(order, remote)
      swap = order.app_swap || {}
      # La hora límite manda la app (swap_deadline); el POS solo la copia.
      remote_deadline = (Time.zone.parse(remote["swap_deadline"].to_s) rescue nil) if remote
      if remote_deadline && remote_deadline != order.app_swap_deadline
        order.update_columns(app_swap_deadline: remote_deadline)
      end
      if remote && remote["status"] == "paid" && remote["swapped_at"].present?
        line = Array(remote["items"]).find { |it| it["id"].to_s == swap["remote_item_id"].to_s }
        return refund_without_swap(order, "no llegó la bebida elegida") unless line
        apply_swap(order, swap, line)
      elsif remote&.dig("swap_declined_at").present?
        refund_without_swap(order, swap["reason"], declined: true, refund_to: remote["refund_to"])
      elsif order.app_swap_deadline && Time.current > order.app_swap_deadline + GRACE
        refund_without_swap(order, swap["reason"])
      end
    end

    def minutes_left(order)
      return (DEFAULT_WAIT / 60).to_i unless order.app_swap_deadline
      [ ((order.app_swap_deadline - Time.current) / 60).ceil, 0 ].max
    end

    def apply_swap(order, swap, line)
      Order.transaction do
        item = Importer.new.add_item(order, line)
        item.chosen_options.update_all(extra_price: 0)
        quantity = item.quantity.to_i
        unit = swap["unit_price"].to_d
        note = [ swap_note(swap, item, line), item.notes.presence ].compact.join(" · ")
        item.update!(app_item_id: line["id"], unit_price: unit, modifiers_price: 0, line_total: unit * quantity, notes: note)
        order.consume_inventory_for!(item)
        order.recalc_total!
        # Vuelve a "Nuevos": updated_at cambia y el aviso suena como pedido nuevo.
        order.update!(app_status: "received", app_swap_deadline: nil, app_swap: swap.merge("chosen" => line["name"]))
      end
    end

    # "🔄 Cambio: Leche Avena → Almendra" o "🔄 Cambio: antes Flat white".
    def swap_note(swap, item, line)
      if swap["option_group"].present?
        picked = item.chosen_options.find { |c| Menu.norm(c.option_group_name) == Menu.norm(swap["option_group"]) }
        "🔄 Cambio: #{swap['option_group']} #{swap['option_choice']} → #{picked&.choice_name || '?'}"
      else
        "🔄 Cambio: antes #{line['swapped_from'].presence || swap['name']}"
      end
    end

    # declined: el cliente dijo que no (la app le regala una bebida en Recompensas).
    # refund_to: "wallet" (a su saldo de la app) u "original" (a su tarjeta / Apple Pay).
    def refund_without_swap(order, reason, declined: false, refund_to: nil)
      what = reason.presence || "no estaba disponible"
      detail =
        if declined
          to = refund_to == "wallet" ? "a su saldo de la app" : "a su tarjeta / Apple Pay"
          "No quiso el cambio (#{what}) · dinero #{to} · bebida de cortesía en la app"
        else
          "No eligió a tiempo (#{what}) · se le devolvió el dinero"
        end
      order.update!(app_swap: (order.app_swap || {}).merge("outcome" => detail))
      AppLink::Orders.refund!(order, reason: "Sin cambio: #{what}", local_reason: detail,
                                     prepared: false, user: Importer.app_user)
    rescue AppLink::Orders::Error => e
      Rails.logger.error("[app] no se pudo devolver el pedido #{order.id} sin cambio: #{e.message}")
    end

    # Pedidos importados antes de guardar el id de cada línea: se busca por posición.
    def remote_item_by_position(order, item)
      remote = Array(Client.orders("inbox")["orders"]).find { |o| o["id"] == order.app_order_id }
      return nil unless remote
      index = order.order_items.reorder(:id).pluck(:id).index(item.id)
      Array(remote["items"]).sort_by { |it| it["id"].to_i }[index.to_i]&.dig("id")
    end

    def offer_error(response)
      case response["error"]
      when "invalid_status" then "La app ya no deja cambiarlo (el pedido está #{response['status']})."
      when "item_not_found" then "La app no encontró esa bebida en el pedido."
      else "La app no aceptó el cambio (#{response['error'] || 'error'})."
      end
    end
  end
end
