module SalesReport
  # Ventas y utilidad de un rango de fechas (solo lee, nunca escribe).
  #
  # - Venta: pedidos completados (no reembolsados ni abiertos). Los de
  #   baristas (staff) se cobran a costo y se muestran aparte.
  # - Costo: lo que cada pieza sacó del inventario a precio de Matriz
  #   (igual que en Ganancias). Las cortesías cuentan como costo sin venta,
  #   y con ellas las pruebas de bebidas nuevas.
  # - Merma: lo registrado en el rango (incluye devoluciones ya preparadas).
  # - Utilidad bruta = venta − costo − merma. No resta renta, sueldos ni Clip.
  class Numbers
    KIND_LABELS = { "bebida" => "Bebidas", "comida" => "Comida", "postre" => "Postres" }.freeze
    PAYMENT_LABELS = {
      "tarjeta" => "Tarjeta", "efectivo" => "Efectivo", "dolares" => "Dólares",
      "transferencia" => "Transferencia", "app" => "App", "sin registrar" => "Sin registrar"
    }.freeze

    attr_reader :from, :to

    def initialize(from, to)
      @from = from
      @to = to
    end

    def call
      orders = Order.completed.where(completed_at: from..to).to_a
      sales = orders.reject { |o| o.payment_method == "cortesía" }
      courtesy_ids = orders.select { |o| o.payment_method == "cortesía" }.map(&:id).to_set
      staff_ids = sales.select(&:staff?).map(&:id).to_set

      items = OrderItem.where(order_id: orders.map(&:id))
                       .includes(:order, :removed_ingredients, :extras,
                                 chosen_options: { option_choice: [ :ingredient, { option_choice_ingredients: :ingredient } ] },
                                 product: [ { recipe_lines: :ingredient }, { product_ingredients: :ingredient } ])
                       .to_a
      costing = Costing::ItemCosts.new(items)
      costs = costing.call

      products = Hash.new { |h, k| h[k] = { name: nil, kind: nil, qty: 0, income: 0.to_d, cost: 0.to_d } }
      by_kind = KIND_LABELS.keys.to_h { |k| [ k, 0.to_d ] }
      sale_cost = 0.to_d
      courtesy_cost = 0.to_d
      courtesy_items = 0
      missing = Hash.new(0)

      items.each do |item|
        result = costs[item.id]
        cost = result&.cost.to_d
        missing[item.product.name] += item.quantity.to_i if result&.source == "sin_receta"
        if courtesy_ids.include?(item.order_id)
          courtesy_cost += cost
          courtesy_items += item.quantity.to_i
          next
        end
        sale_cost += cost
        p = products[item.product_id]
        p[:name] = item.product.name
        p[:kind] = item.product.kind
        p[:qty] += item.quantity.to_i
        p[:income] += item.line_total.to_d
        p[:cost] += cost
        by_kind[item.product.kind] = by_kind.fetch(item.product.kind, 0.to_d) + item.line_total.to_d
      end

      drink_tests = DrinkTest.live.where(created_at: from..to)
      courtesy_cost += drink_tests.sum(:cost).to_d
      courtesy_items += drink_tests.count

      revenue = sales.sum { |o| o.total.to_d }
      staff_revenue = sales.select { |o| staff_ids.include?(o.id) }.sum { |o| o.total.to_d }
      public_count = sales.count { |o| !staff_ids.include?(o.id) }
      mermas = Merma.where(created_at: from..to).includes(:ingredient).to_a
      merma = mermas.sum(&:cost).to_d
      merma_by_motive = mermas.group_by(&:motive).transform_values { |l| l.sum(&:cost).to_d }
                              .reject { |_, v| v.zero? }.sort_by { |_, v| -v }.to_h
      profit = revenue - sale_cost - courtesy_cost - merma

      rows = products.values.map { |p| p.merge(profit: p[:income] - p[:cost]) }

      {
        from: from, to: to,
        orders: sales.size, public_orders: public_count,
        revenue: revenue,
        ticket: public_count.positive? ? ((revenue - staff_revenue) / public_count).round(2) : 0.to_d,
        items: rows.sum { |r| r[:qty] },
        by_payment: by_payment(sales),
        by_kind: by_kind.reject { |_, v| v.zero? },
        sale_cost: sale_cost,
        courtesy_count: courtesy_ids.size, courtesy_items: courtesy_items, courtesy_cost: courtesy_cost,
        staff_orders: staff_ids.size, staff_revenue: staff_revenue,
        merma: merma,
        merma_by_motive: merma_by_motive,
        refunds: Order.refunded.where(refunded_at: from..to).count,
        profit: profit,
        margin: revenue.positive? ? (profit / revenue * 100).round(1) : nil,
        cost_pct: revenue.positive? ? ((sale_cost + courtesy_cost + merma) / revenue * 100).round(1) : nil,
        top_sellers: rows.sort_by { |r| -r[:income] }.first(5),
        top_profit: rows.sort_by { |r| -r[:profit] }.first(5),
        missing_recipe: missing,
        zero_cost: costing.zero_cost_ingredients.to_a.sort,
        by_hour: by_hour(sales)
      }
    end

    private

    def by_payment(orders)
      tally = Hash.new(0.to_d)
      orders.each do |o|
        amounts = o.amounts_by_method
        amounts = { "sin registrar" => o.total.to_d } if amounts.empty?
        amounts.each { |k, v| tally[k] += v.to_d }
      end
      tally.reject { |_, v| v.zero? }.sort_by { |_, v| -v }.to_h
    end

    def by_hour(orders)
      orders.group_by { |o| o.completed_at.in_time_zone.hour }
            .transform_values { |list| list.sum { |o| o.total.to_d } }
            .sort.to_h
    end
  end
end
