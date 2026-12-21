# Ventas por día: totals by payment method, the last two weeks, and which
# products sold most and least in each shift. Refunded orders are not sales,
# and cortesías count apart (they bring no money).
class VentasController < ApplicationController
  require_section :ventas

  METHODS = %w[efectivo tarjeta dolares app transferencia].freeze
  METHOD_LABELS = { "efectivo" => "Efectivo", "tarjeta" => "Tarjeta",
                    "dolares" => "Dólares", "app" => "App", "transferencia" => "Transferencia" }.freeze
  HISTORY_DAYS = 14
  RANK_SIZE = 5

  def index
    @day = parse_day(params[:dia]) || Time.zone.today
    orders = completed_in(@day.all_day).includes(:user, :barista, order_items: :product).to_a
    @orders = orders.sort_by(&:completed_at).reverse
    # Los devueltos no son venta: solo se listan, tachados, para ver qué pasó.
    @refunded = Order.refunded.where(completed_at: @day.all_day)
                     .includes(:user, :refunded_by_user, order_items: :product).order(completed_at: :desc).to_a
    paid =orders.reject { |o| o.payment_method == "cortesía" }

    @summary = summarize(paid)
    @courtesies = orders.count { |o| o.payment_method == "cortesía" }
    # Cortesías de baristas del día: cuántos productos gratis tomó cada una.
    @staff_courtesies = orders.select { |o| o.staff? && o.barista }
                              .group_by(&:barista)
                              .transform_values { |os| os.sum { |o| o.order_items.select(&:staff_courtesy?).sum(&:quantity) } }
                              .select { |_, n| n.positive? }
                              .sort_by { |b, _| b.name }

    # Promos navideñas del día: cuántas de cada una y cuánto se regaló.
    promo_orders = paid.select { |o| o.promo.present? }
    @promos = {
      count: promo_orders.size,
      given: promo_orders.sum { |o| o.order_items.sum { |i| i.promo_discount.to_d } },
      by_code: promo_orders.group_by(&:promo).transform_values(&:size).sort_by { |c, _| c.to_i }
    }

    @shifts = CashCount::SHIFTS.map do |shift|
      list = paid.select { |o| shift_of(o) == shift }
      ranking = product_ranking(list)
      { key: shift, label: CashCount::SHIFT_LABELS[shift], total: list.sum { |o| o.total.to_d },
        orders: list.size, top: ranking.first(RANK_SIZE),
        bottom: ranking.size > RANK_SIZE ? ranking.last([ ranking.size - RANK_SIZE, RANK_SIZE ].min).reverse : [] }
    end

    sold_ids = paid.flat_map { |o| o.order_items.map(&:product_id) }.uniq
    @not_sold = Product.where(active: true).where.not(id: sold_ids).order(:kind, :name).pluck(:name)

    @history = history
    # Transfers are no longer accepted: the column only shows when old ones exist.
    @show_transfer_column = @history.any? { |h| h[:by_method]["transferencia"].to_d.positive? }
  end

  private

  def completed_in(range)
    Order.completed.where(completed_at: range)
  end

  # Before 14:00 is mañana, after is tarde (same rule as Caja).
  def shift_of(order)
    order.completed_at.in_time_zone.hour < 14 ? "manana" : "tarde"
  end

  def summarize(orders)
    by_method = Hash.new(0.to_d)
    orders.each { |o| o.amounts_by_method.each { |m, amount| by_method[m] += amount.to_d } }
    # Los dólares se muestran en US$, tal como entraron a la caja.
    { total: orders.sum { |o| o.total.to_d }, orders: orders.size, by_method: by_method,
      usd: orders.sum { |o| o.usd_amount } }
  end

  def product_ranking(orders)
    rows = Hash.new { |h, k| h[k] = { qty: 0, amount: 0.to_d } }
    orders.each do |o|
      o.order_items.each do |item|
        row = rows[item.product&.name || "Producto eliminado"]
        row[:qty] += item.quantity.to_i
        row[:amount] += item.line_total.to_d
      end
    end
    rows.map { |name, r| r.merge(name: name) }.sort_by { |r| [ -r[:qty], -r[:amount], r[:name] ] }
  end

  # "Dólares US$20 · cambio $125" / "Efectivo $100 + Tarjeta $50".
  def method_label(order)
    case order.payment_method
    when "dividido"
      (order.payment_splits || []).map { |s| "#{METHOD_LABELS[s["method"]] || s["method"]} $#{format('%.2f', s["amount"].to_d)}" }.join(" + ")
    when "dolares"
      label = "Dólares"
      label += " US$#{format('%.2f', order.usd_received)}" if order.usd_received.to_d.positive?
      change = order.usd_change_mxn
      label += " · cambio $#{format('%.2f', change)}" if change&.positive?
      label
    when "cortesía" then "Cortesía"
    when nil then "Sin registrar"
    else METHOD_LABELS[order.payment_method] || order.payment_method.capitalize
    end
  end
  helper_method :method_label

  def history
    from = (Time.zone.today - (HISTORY_DAYS - 1)).beginning_of_day
    orders = completed_in(from..Time.current)
             .where("orders.payment_method IS NULL OR orders.payment_method != ?", "cortesía").to_a
    by_day = orders.group_by { |o| o.completed_at.in_time_zone.to_date }
    (0...HISTORY_DAYS).map do |i|
      day = Time.zone.today - i
      summarize(by_day[day] || []).merge(day: day)
    end
  end

  def parse_day(value)
    return nil if value.blank?
    day = Date.parse(value.to_s)
    day > Time.zone.today ? nil : day
  rescue ArgumentError
    nil
  end
end
