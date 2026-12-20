module AppLink
  # Trae los pedidos pagados en la app y los registra en el POS como venta
  # "App": descuenta inventario con las recetas igual que una venta en caja.
  # Cada pedido de la app entra una sola vez (índice único en app_order_id).
  class Importer
    APP_USER_NAME = "app".freeze
    # Para no pedirle a la app más de una vez cada pocos segundos aunque haya
    # varios iPads abiertos.
    MIN_INTERVAL = 4.seconds

    Result = Struct.new(:imported, :errors, keyword_init: true)

    def self.run(force: false)
      return Result.new(imported: [], errors: []) unless Client.configured?
      unless force
        last = Rails.cache.read("app_link:last_import")
        return Result.new(imported: [], errors: []) if last && last > MIN_INTERVAL.ago
      end
      Rails.cache.write("app_link:last_import", Time.current, expires_in: 1.minute)
      new.run
    end

    # Usuario del sistema a nombre de quien quedan las ventas de la app.
    # Nadie entra con él: su contraseña es aleatoria y no se guarda.
    def self.app_user
      User.find_by(name: APP_USER_NAME) ||
        User.create!(name: APP_USER_NAME, role: "barista", password: SecureRandom.base58(48))
    end

    def run
      imported = []
      errors = []
      push_pending_statuses
      Loyalty.retry_pending
      MenuSync.run_if_changed

      orders = Array(Client.orders("inbox")["orders"])
      orders.each do |remote|
        local = Order.find_by(app_order_id: remote["id"])
        if remote["cancel_requested_at"].present?
          note_cancelled(remote) if cancel_for_customer(local, remote)
          next
        end
        if local
          # Ya está en el POS pero la app no se enteró (se cortó internet): avisarle otra vez.
          acknowledge(local, remote) if remote["pos_order_id"].blank?
          lang = remote["customer_language"].presence
          local.update_columns(app_customer_language: lang) if lang && lang != local.app_customer_language
          Swap.reconcile(local, remote) if local.app_status == Order::APP_SWAP_STATUS
          next
        end
        next if remote["pos_order_id"].present? # registrado en otro POS (no debería pasar)

        order = import(remote)
        acknowledge(order, remote)
        imported << order
      rescue StandardError => e
        Rails.logger.error("[app] pedido #{remote['number']}: #{e.class}: #{e.message}")
        errors << "Pedido de la app ##{remote['number']} de #{remote['customer'].presence || 'un cliente'} no entró al POS: #{e.message}. Avísale al admin."
      end
      # Cambios ofrecidos cuyo pedido ya no sale en la bandeja: se revisa el plazo.
      remote_ids = orders.map { |o| o["id"] }
      Order.from_app.completed.where(app_status: Order::APP_SWAP_STATUS).where.not(app_order_id: remote_ids)
           .find_each { |local| Swap.reconcile(local, nil) }
      errors = recent_cancellations + errors
      Rails.cache.write("app_link:errors", errors, expires_in: 1.minute)
      Result.new(imported: imported, errors: errors)
    rescue Client::Error => e
      Result.new(imported: imported || [], errors: [ e.message ])
    end

    # Agrega una línea de la app al pedido del POS y la devuelve. También la usa Swap.
    def add_item(order, line)
      product = Product.find_by(id: line["pos_id"])
      raise Menu::Unmapped, "producto #{line['name']} (id #{line['pos_id']}) no existe en el POS" unless product

      picked, missing = Menu.choices_for(product, size: line["size"], decaf: line["decaf"], selections: line["selections"])
      quantity = line["quantity"].to_i.clamp(1, 20)
      notes = [ line["note"].to_s.strip.presence ]
      notes << "⚠ Pidió en la app (no está en el POS): #{missing.join(', ')}" if missing.any?
      item = order.order_items.create!(
        product: product, quantity: quantity, unit_price: product.price.to_d,
        modifiers_price: 0, line_total: product.price.to_d * quantity,
        notes: notes.compact.join(" · ").presence, app_item_id: line["id"].presence
      )
      picks = Hash.new(0)
      picked.each do |choice, count|
        group = choice.option_group
        item.chosen_options.create!(
          option_choice: choice, option_group_name: group.name, choice_name: choice.name,
          extra_price: group.pick_price(choice, picks[group.id]), quantity: count
        )
        picks[group.id] += 1
      end
      item.recalc_line_total!
      item
    end

    private

    def import(remote)
      user = self.class.app_user
      Order.transaction do
        order = Order.create!(
          user: user, status: "open", total: 0, source: "app",
          app_order_id: remote["id"], app_order_number: remote["number"],
          app_service_mode: remote["service_mode"], app_status: "received",
          app_customer_language: remote["customer_language"].presence,
          customer_name: remote["customer"].to_s.strip.presence || "Cliente app"
        )
        Array(remote["items"]).each { |line| add_item(order, line) }
        order.reload.recalc_total!

        charged = remote["total"].to_d
        diff = charged - order.total.to_d
        order.update!(app_price_diff: diff)
        # El dinero que entró es lo que cobró la app: la última línea absorbe la diferencia
        # para que Ventas, Ganancias y el corte cuadren con Stripe.
        absorb_difference(order, diff) unless diff.zero?

        order.complete!(payment_method: "app")
        order
      end
    end

    CANCEL_NOTICE_FOR = 2.minutes

    # El cliente canceló desde la app. Si ya estaba en el POS se devuelve la venta completa;
    # si todavía no entraba, solo se le regresa su dinero y nunca se registra la venta.
    def cancel_for_customer(local, remote)
      return Orders.customer_cancel!(local) if local
      response = Client.orders("refund", order_id: remote["id"], reason: Orders::CUSTOMER_CANCEL_REASON)
      Rails.logger.error("[app] cancelación del pedido #{remote['number']}: #{response['error']}") unless response["ok"]
      response["ok"] ? true : false
    end

    # Aviso para la barra (sale un par de minutos en la franja de avisos del POS).
    def note_cancelled(remote)
      who = remote["customer"].to_s.strip.presence || "el cliente"
      message = "Pedido de la app ##{remote['number']} de #{who}: lo canceló el cliente. " \
                "No lo prepares; ya se le devolvió su dinero y los insumos regresaron al stock."
      list = (Rails.cache.read("app_link:cancelled") || []) << { "message" => message, "at" => Time.current.to_f }
      Rails.cache.write("app_link:cancelled", list.last(10), expires_in: CANCEL_NOTICE_FOR)
    end

    def recent_cancellations
      (Rails.cache.read("app_link:cancelled") || [])
        .select { |c| c["at"].to_f > CANCEL_NOTICE_FOR.ago.to_f }.map { |c| c["message"] }
    end

    def absorb_difference(order, diff)
      item = order.order_items.reorder(:id).last
      per_unit = (diff / item.quantity.to_i).round(2)
      item.update!(unit_price: [ item.unit_price.to_d + per_unit, 0.to_d ].max)
      item.recalc_line_total!
      order.recalc_total!
    end

    # Le dice a la app que ya está en el POS y le manda el tipo de cada producto
    # para que dé los sellos con las mismas reglas que la caja.
    def acknowledge(order, remote)
      items = order.order_items.includes(:product).map do |it|
        { product_id: it.product_id.to_s, kind: it.product.kind, subkind: it.product.subkind,
          qty: it.quantity, name: it.product.name }
      end
      Client.orders("ack", order_id: remote["id"], pos_order_id: order.id.to_s, items: items)
    end

    # Estados que no se pudieron mandar (sin internet) se reintentan aquí.
    def push_pending_statuses
      Order.where(source: "app").where.not(app_status_pending: nil).find_each do |order|
        Client.orders("status", order_id: order.app_order_id, status: order.app_status_pending)
        order.update_columns(app_status_pending: nil)
      rescue Client::Error
        break
      end
    end
  end
end
