module AppLink
  # Sellos y cafés gratis de la app en la caja.
  # - Con el teléfono solo se suman sellos.
  # - Canjear (café gratis por sellos o café regalado) pide el QR del cliente.
  # Avisarle a la app nunca detiene un cobro: si no hay internet queda
  # "pending" y se reintenta solo (ver retry_pending).
  module Loyalty
    class Error < StandardError; end

    QR_PREFIX = "ENDEMICO:".freeze
    FREE_STAMPS = "stamps".freeze

    module_function

    # Lo que escanea la cámara o escribe el barista, limpio.
    def normalize(code)
      text = code.to_s.strip
      return "#{QR_PREFIX}#{text.sub(/\A#{QR_PREFIX}/io, '').gsub(/[^A-Za-z0-9]/, '').upcase}" if text.match?(/\A#{QR_PREFIX}/io)
      return "#{QR_PREFIX}#{text.upcase}" if text.match?(/\A[A-Za-z0-9]{8}\z/) && text.match?(/[A-Za-z]/)
      text.gsub(/[^0-9+]/, "")
    end

    def identify!(order, code)
      raise Error, "Este pedido es de baristas: no lleva sellos." if order.staff?
      code = normalize(code)
      raise Error, "Escanea el QR o escribe el teléfono completo." if code.length < 10
      data = Client.loyalty("customer", code: code)
      raise Error, "No encontramos a nadie con ese QR o teléfono." unless data["found"]

      order.transaction do
        clear_rewards!(order)
        order.update!(loyalty_code: code, loyalty_name: data["name"].to_s.strip.presence || "Cliente app",
                      loyalty_by_qr: data["by_qr"] == true, loyalty_snapshot: data.slice("stamps", "stamps_for_reward", "rewards_available", "gifts"))
      end
      data
    rescue Client::Error => e
      raise Error, e.message
    end

    def forget!(order)
      order.transaction do
        clear_rewards!(order)
        order.update!(loyalty_code: nil, loyalty_name: nil, loyalty_by_qr: false, loyalty_snapshot: nil, loyalty_status: nil)
      end
    end

    def gifts(order)
      Array(order.loyalty_snapshot&.dig("gifts"))
    end

    def free_drinks_available(order)
      return 0 unless order.loyalty_by_qr
      # Un café gratis por sellos por venta.
      used = order.order_items.any? { |i| i.reward == FREE_STAMPS }
      (order.loyalty_snapshot&.dig("rewards_available").to_i.positive? && !used) ? 1 : 0
    end

    def eligible?(item)
      item.reward.nil? && item.quantity.to_i == 1 && stamps?(item.product)
    end

    # Agua, refrescos y el refill de americano no dan sello ni se canjean.
    def stamps?(product)
      product.drink? && product.subkind != "refrescos" && !product.name.to_s.match?(/\brefill\b/i)
    end

    # Qué premios se pueden usar en esta línea: [[etiqueta, reward]].
    def options_for(order, item)
      return [] unless order.loyalty_by_qr && eligible?(item)
      used = order.order_items.map(&:reward).compact
      opts = []
      opts << [ "Usar bebida gratis", FREE_STAMPS ] if free_drinks_available(order).positive?
      gifts(order).each do |g|
        next unless g["pos_id"].to_i == item.product_id
        next if used.include?("gift:#{g['id']}")
        opts << [ "Usar regalo de #{g['from'].presence || 'alguien'}", "gift:#{g['id']}" ]
      end
      opts
    end

    # Deja la bebida en $0, con todo y extras (leche vegetal, shots...; ver OrderItem#recalc_line_total!).
    def apply_reward!(order, item, reward)
      raise Error, "Para canjear hay que escanear el QR del cliente." unless order.loyalty_by_qr
      unless options_for(order, item).any? { |_, r| r == reward }
        raise Error, "Ese premio no aplica a #{item.product.name} (debe ser 1 bebida sin otro premio)."
      end
      item.transaction do
        item.update!(reward: reward, unit_price: 0)
        size = item.chosen_options.find { |c| c.option_group_name.to_s.strip.downcase.in?(OptionGroup::SIZE_NAMES) }
        size&.update!(extra_price: 0)
        item.recalc_line_total!
        order.recalc_total!
      end
    end

    def remove_reward!(order, item)
      return unless item.reward
      product = item.product
      item.transaction do
        item.update!(reward: nil, unit_price: order.price_for(product))
        size = item.chosen_options.includes(:option_choice).find { |c| c.option_group_name.to_s.strip.downcase.in?(OptionGroup::SIZE_NAMES) }
        size&.update!(extra_price: order.choice_extra_for(product, size.option_choice, size.option_choice.extra_price))
        item.recalc_line_total!
        order.recalc_total!
      end
    end

    def clear_rewards!(order)
      order.order_items.where.not(reward: nil).find_each { |item| remove_reward!(order, item) }
    end

    # Después de cobrar: canjea los premios y suma los sellos de lo que sí se pagó.
    def after_sale(order)
      return if order.loyalty_code.blank? || order.from_app?
      order.update_columns(loyalty_status: "pending")
      sync_sale(order)
    end

    def sync_sale(order)
      items = order.order_items.includes(:product).to_a
      items.select(&:reward).each do |item|
        response =
          if item.reward == FREE_STAMPS
            Client.loyalty("redeem", phone: order.loyalty_code, pos_order_id: order.id.to_s)
          else
            Client.loyalty("gift_redeem", code: order.loyalty_code, gift_id: item.reward.delete_prefix("gift:"), pos_order_id: order.id.to_s)
          end
        Rails.logger.warn("[app] canje #{order.id}: #{response['error']}") unless response["ok"]
      end
      # Promo navideña 13: doble sello en los cafés.
      double = order.promo.to_s == "13"
      paid = items.reject(&:reward).select { |it| stamps?(it.product) }.map do |it|
        qty = double && ::Orders::ChristmasPromo.coffee?(it.product) ? it.quantity.to_i * 2 : it.quantity
        { product_id: it.product_id.to_s, kind: it.product.kind, subkind: it.product.subkind, qty: qty, name: it.product.name }
      end
      Client.loyalty("award", phone: order.loyalty_code, pos_order_id: order.id.to_s, items: paid) if paid.any?
      order.update_columns(loyalty_status: "done")
    rescue Client::Error => e
      Rails.logger.warn("[app] sellos de #{order.id} pendientes: #{e.message}")
    end

    # Devolución: quita los sellos y regresa lo canjeado.
    def after_refund(order)
      return if order.loyalty_code.blank? || order.from_app?
      order.update_columns(loyalty_status: "refund_pending")
      Client.loyalty("refund", pos_order_id: order.id.to_s)
      order.update_columns(loyalty_status: "refunded")
    rescue Client::Error => e
      Rails.logger.warn("[app] devolución de sellos #{order.id} pendiente: #{e.message}")
    end

    def retry_pending
      Order.where(loyalty_status: %w[pending refund_pending]).where.not(loyalty_code: nil).limit(10).each do |order|
        if order.loyalty_status == "pending" && order.status == "completed"
          sync_sale(order)
        elsif order.loyalty_status == "refund_pending" || order.status == "refunded"
          after_refund(order)
        end
      end
    end
  end
end
