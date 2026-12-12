module Orders
  # Cortesías de baristas: cada barista tiene DAILY productos gratis al día
  # (cualquier cosa del menú menos sándwiches, que siempre pagan su costo).
  # Lo demás se cobra al costo, como siempre. Todo descuenta inventario igual.
  #
  # apply! reparte lo que le queda del día entre los productos del pedido
  # abierto, en el orden en que se agregaron. Se llama después de cada cambio
  # al carrito y justo antes de cobrar.
  class StaffAllowance
    DAILY = 2

    def self.eligible?(product)
      !(product.batch_production? || product.name.to_s.match?(/s[aá]ndwich/i))
    end

    # Productos gratis que la barista ya tomó hoy en pedidos cobrados.
    # Un pedido devuelto deja de contar.
    def self.used_today(barista, except_order: nil)
      return 0 unless barista

      scope = OrderItem.joins(:order)
                       .where(staff_courtesy: true,
                              orders: { staff: true, status: "completed", barista_id: barista.id,
                                        completed_at: Time.zone.now.all_day })
      scope = scope.where.not(order_id: except_order.id) if except_order
      scope.sum(:quantity)
    end

    def self.remaining_today(barista, except_order: nil)
      [ DAILY - used_today(barista, except_order: except_order), 0 ].max
    end

    # Cuántos gratis quedan contando también lo que ya está en el pedido abierto.
    def self.remaining_for(order)
      return 0 unless order&.staff? && order.barista

      in_cart = order.order_items.select(&:staff_courtesy?).sum(&:quantity)
      [ remaining_today(order.barista, except_order: order) - in_cart, 0 ].max
    end

    def self.apply!(order)
      return unless order&.staff?

      left = order.barista ? remaining_today(order.barista, except_order: order) : 0
      OrderItem.transaction do
        order.order_items.includes(:product).reload.sort_by(&:id).each do |item|
          free = eligible?(item.product) && item.quantity <= left
          left -= item.quantity if free
          next if item.staff_courtesy? == free

          item.update!(staff_courtesy: free)
          item.recalc_line_total!
        end
        order.recalc_total!
      end
    end
  end
end
