class GananciasController < ApplicationController
  before_action :require_admin!

  KIND_LABELS = { "bebida" => "Bebidas", "comida" => "Comida", "postre" => "Postres" }.freeze
  RANGES = { "hoy" => "Hoy", "7d" => "7 días", "mes" => "Este mes", "todo" => "Todo" }.freeze

  # Per product: what we charged minus what it cost us. Cost is the product's
  # current cost; cortesías count as cost with no income.
  def index
    @range = RANGES.key?(params[:rango]) ? params[:rango] : nil
    @from, @to = date_range

    items = OrderItem.joins(:order).where(orders: { status: "completed" })
    items = items.where(orders: { completed_at: @from..@to }) if @from || @to

    courtesy = "orders.payment_method = 'cortesía'"
    stats = items.group(:product_id).pluck(
      :product_id,
      Arel.sql("SUM(CASE WHEN #{courtesy} THEN 0 ELSE order_items.quantity END)"),
      Arel.sql("SUM(CASE WHEN #{courtesy} THEN order_items.quantity ELSE 0 END)"),
      Arel.sql("SUM(CASE WHEN #{courtesy} THEN 0 ELSE order_items.line_total END)")
    ).to_h { |id, sold, given, income| [ id, [ sold.to_i, given.to_i, income.to_d ] ] }

    products = Product.where(active: true).or(Product.where(id: stats.keys))
    rows = products.map do |p|
      sold, given, income = stats[p.id] || [ 0, 0, 0.to_d ]
      cost = (sold + given) * p.cost.to_d
      { product: p, sold: sold, given: given, income: income, cost: cost,
        profit: income - cost, no_cost: p.cost.to_d.zero? }
    end

    @sections = Product::KINDS.filter_map do |kind|
      list = rows.select { |r| r[:product].kind == kind }
      next if list.empty?
      list.sort_by! { |r| [ r[:sold] + r[:given] > 0 ? 0 : 1, -r[:profit], r[:product].name ] }
      { kind: kind, label: KIND_LABELS[kind], rows: list, totals: totals_for(list) }
    end

    @totals = totals_for(rows)
    @missing_cost = rows.count { |r| r[:no_cost] && (r[:sold] + r[:given]).positive? }
  end

  private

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
