module AppLink
  # Lo que hace la barra con un pedido de la app: Preparando, Listo, Entregado
  # o devolverlo. El estado se guarda primero en el POS; si no hay internet se
  # le avisa a la app en el siguiente intento (Importer#push_pending_statuses).
  module Orders
    class Error < StandardError; end

    NEXT = { "received" => "preparing", "preparing" => "ready", "ready" => "completed" }.freeze

    module_function

    def advance!(order, to:)
      raise Error, "Ese pedido no es de la app." unless order.from_app?
      raise Error, "El pedido ya fue devuelto." if order.status == "refunded"
      current = order.app_status
      order_rank = Order::APP_STATUSES.index(current).to_i
      return order if Order::APP_STATUSES.index(to).to_i <= order_rank

      attrs = { app_status: to, app_status_pending: to }
      attrs[:app_preparing_at] = order.app_preparing_at || Time.current if to == "preparing"
      if %w[ready completed].include?(to)
        attrs[:prepared_at] = order.prepared_at || Time.current
        attrs[:app_ready_at] = order.app_ready_at || Time.current
      end
      order.update!(attrs)
      push(order)
      order
    end

    def push(order)
      Client.orders("status", order_id: order.app_order_id, status: order.app_status_pending)
      order.update_columns(app_status_pending: nil)
    rescue Client::Error => e
      Rails.logger.warn("[app] estado de #{order.id} pendiente: #{e.message}")
    end

    # Devuelve el dinero en la app (Stripe o saldo) y luego la venta en el POS,
    # con la misma pregunta de siempre: ¿ya se preparó? (merma) o no (regresa al stock).
    # Si la app no confirma la devolución, el POS no toca nada.
    # local_reason: lo que queda en el POS si es distinto de lo que ve el cliente.
    def refund!(order, reason:, prepared:, user:, local_reason: nil)
      raise Error, "Ese pedido no es de la app." unless order.from_app?
      if reason.to_s.strip.length < Order::REFUND_REASON_MIN
        raise Error, "escribe el motivo de la devolución (mínimo #{Order::REFUND_REASON_MIN} letras)"
      end

      response = Client.orders("refund", order_id: order.app_order_id, reason: reason.to_s.strip)
      raise Error, refund_error(response["error"]) unless response["ok"]

      order.refund!(reason: local_reason.presence || reason, user: user, prepared: prepared)
      order.update!(app_status: "refunded", app_status_pending: nil)
      order
    rescue Client::Error => e
      raise Error, "#{e.message} No se devolvió nada; intenta cuando regrese el internet."
    end

    CUSTOMER_CANCEL_REASON = "Cancelado por el cliente desde la app".freeze

    # El cliente canceló en la app antes de que la barra empezara (la app solo lo deja en
    # "Recibido"). Sin PIN ni preguntas: se le devuelve el dinero y los insumos regresan al
    # stock. Si por una carrera la barra ya lo había marcado listo, lo usado se va a merma.
    # Devuelve true si quedó devuelto.
    def customer_cancel!(order)
      return true if order.status == "refunded"
      prepared = %w[ready completed].include?(order.app_status)
      refund!(order, reason: CUSTOMER_CANCEL_REASON, prepared: prepared, user: Importer.app_user)
      true
    rescue Error, ArgumentError, ActiveRecord::RecordInvalid => e
      Rails.logger.error("[app] no se pudo cancelar el pedido #{order.id} (lo pidió el cliente): #{e.message}")
      false
    end

    def refund_error(code)
      case code
      when "refund_failed" then "Stripe no pudo devolver el pago. Intenta otra vez o revisa Stripe."
      when "payments_not_configured" then "Los pagos de la app no están configurados."
      else "La app no aceptó la devolución (#{code})."
      end
    end
  end
end
