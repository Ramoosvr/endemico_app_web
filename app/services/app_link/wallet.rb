module AppLink
  # Fase 3: cobrar en caja con el saldo de la Cartera de la app.
  # El cliente enseña su QR de pago (EPAY:..., cambia cada 30 s). La venta queda con
  # método "app" (no entra a caja). Si algo falla, la venta no se cierra.
  module Wallet
    class Error < StandardError; end

    PREFIX = /\AEPAY:/i

    module_function

    def charge!(order, code)
      raise Error, "Este pedido es de baristas: no se cobra con saldo." if order.staff?
      raise Error, "El carrito está vacío." if order.order_items.empty?
      raise Error, "No hay nada que cobrar (total $0)." unless order.total.to_d.positive?
      code = code.to_s.strip
      raise Error, "Ese no es el QR de pago. Pídele que abra Pagar en caja en su app." unless code.match?(PREFIX)

      # Si ya escaneaste su QR de sellos, los sellos los da ese flujo.
      items = order.loyalty_code.present? ? [] : stamp_items(order)
      result = nil
      order.transaction do
        order.complete!(payment_method: "app")
        result = Client.loyalty("wallet_charge", code: code, pos_order_id: order.id.to_s,
                                                 amount: order.total.to_d.to_f, items: items)
        raise Error, charge_error(result) unless result["ok"]
        order.update!(loyalty_name: order.loyalty_name.presence || result["name"].to_s.strip.presence)
      end
      Loyalty.after_sale(order)
      result
    rescue Client::Error => e
      raise Error, "No se pudo cobrar con saldo (#{e.message}). La venta sigue abierta; intenta otra vez."
    end

    def refund!(order)
      result = Client.loyalty("wallet_refund", pos_order_id: order.id.to_s)
      raise Error, "La app no encontró ese cobro con saldo." unless result["ok"]
      result
    rescue Client::Error => e
      raise Error, "No se pudo regresar el saldo (#{e.message}). Intenta otra vez."
    end

    def stamp_items(order)
      order.order_items.includes(:product).reject(&:reward).select { |it| Loyalty.stamps?(it.product) }.map do |it|
        { product_id: it.product_id.to_s, kind: it.product.kind, subkind: it.product.subkind, qty: it.quantity, name: it.product.name }
      end
    end

    def charge_error(result)
      case result["error"]
      when "expired" then "El QR de pago ya venció. Pídele que lo muestre otra vez."
      when "invalid_code" then "Ese QR de pago ya se usó o no es válido. Pídele que lo muestre otra vez."
      when "insufficient" then "No le alcanza el saldo: tiene $#{format('%.2f', result['balance'].to_d)}. Cobra con otro método."
      else "La app no aceptó el cobro (#{result['error'] || 'error'})."
      end
    end
  end
end
