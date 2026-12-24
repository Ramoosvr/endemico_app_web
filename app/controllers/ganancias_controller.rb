class GananciasController < ApplicationController
  require_section :ganancias

  KIND_LABELS = { "bebida" => "Bebidas", "comida" => "Comida", "postre" => "Postres" }.freeze
  RANGES = { "hoy" => "Hoy", "7d" => "7 días", "mes" => "Este mes", "todo" => "Todo" }.freeze

  # Per product: what we charged minus what it cost us. The cost comes from
  # Matriz: what each sale took out of inventory (milk, protein, extra
  # aderezo…) at that day's unit price. Cortesías count as cost with no income.
  def index
    @range = RANGES.key?(params[:rango]) ? params[:rango] : nil
    @from, @to = date_range

    orders = Order.where(status: "completed")
    orders = orders.where(completed_at: @from..@to) if @from || @to
    items = OrderItem.where(order_id: orders.select(:id))
                     .includes(:order, :removed_ingredients, :extras,
                               chosen_options: { option_choice: [ :ingredient, { option_choice_ingredients: :ingredient } ] },
                               product: [ { recipe_lines: :ingredient }, { product_ingredients: :ingredient } ])
                     .to_a

    costing = Costing::ItemCosts.new(items)
    costs = costing.call
    @zero_cost_ingredients = costing.zero_cost_ingredients.to_a.sort

    stats = Hash.new { |h, k| h[k] = { sold: 0, given: 0, income: 0.to_d, cost: 0.to_d, estimated: 0, missing: 0 } }
    items.each do |item|
      s = stats[item.product_id]
      qty = item.quantity.to_i
      if item.order.payment_method == "cortesía"
        s[:given] += qty
      else
        s[:sold] += qty
        s[:income] += item.line_total.to_d
      end
      result = costs[item.id]
      s[:cost] += result.cost
      s[:estimated] += qty if result.source == "receta"
      s[:missing] += qty if result.source == "sin_receta"
    end

    products = Product.where(active: true).or(Product.where(id: stats.keys))
    rows = products.map do |p|
      s = stats.fetch(p.id) { { sold: 0, given: 0, income: 0.to_d, cost: 0.to_d, estimated: 0, missing: 0 } }
      pieces = s[:sold] + s[:given]
      { product: p, sold: s[:sold], given: s[:given], income: s[:income], cost: s[:cost],
        profit: s[:income] - s[:cost], estimated: s[:estimated], missing: s[:missing],
        unit_cost: pieces.positive? && s[:missing] < pieces ? s[:cost] / (pieces - s[:missing]) : nil }
    end

    @sections = Product::KINDS.filter_map do |kind|
      list = rows.select { |r| r[:product].kind == kind }
      next if list.empty?
      list.sort_by! { |r| [ r[:sold] + r[:given] > 0 ? 0 : 1, -r[:profit], r[:product].name ] }
      { kind: kind, label: KIND_LABELS[kind], rows: list, totals: totals_for(list) }
    end

    @totals = totals_for(rows)
    add_drink_tests
    @missing_recipe = rows.select { |r| r[:missing].positive? }.map { |r| r[:product].name }
    @estimated = rows.sum { |r| r[:estimated] }
  end

  private

  # Pruebas de bebidas nuevas: no son de ningún producto, solo suman al costo total.
  def add_drink_tests
    tests = DrinkTest.live
    tests = tests.where(created_at: @from..@to) if @from || @to
    @drink_tests_cost = tests.sum(:cost).to_d
    @totals[:cost] += @drink_tests_cost
    @totals[:profit] -= @drink_tests_cost
    @totals[:margin] = (@totals[:profit] / @totals[:income] * 100).round(1) if @totals[:income].positive?
  end

  def totals_for(list)
    income = list.sum { |r| r[:income] }
    cost   = list.sum { |r| r[:cost] }
    { sold: list.sum { |r| r[:sold] }, given: list.sum { |r| r[:given] },
      income: income, cost: cost, profit: income - cost,
      margin: income.positive? ? ((income - cost) / income * 100).round(1) : nil }
  end

  def date_range
    now = Time.current
    case @range
    when "hoy"  then [ now.beginning_of_day, now ]
    when "7d"   then [ 6.days.ago.beginning_of_day, now ]
    when "mes"  then [ now.beginning_of_month, now ]
    when "todo" then [ nil, nil ]
    else
      from = parse_date(params[:from])&.beginning_of_day
      to   = parse_date(params[:to])&.end_of_day
      [ from, to ]
    end
  end

  def parse_date(value)
    return nil if value.blank?
    Time.zone.parse(value.to_s)
  rescue ArgumentError
    nil
  end
end
