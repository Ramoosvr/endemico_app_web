module Metrics
  # Estimate of what this week (Monday–Sunday) will sell, from the average of
  # each weekday over the last WEEKS weeks (only days since the POS started
  # selling count, so a new POS is not dragged down by empty weeks).
  #
  # - days: estimate vs real for each day of this week;
  # - projected: real of the days already gone + estimate of what is left;
  # - products: units each product sells in an average week;
  # - insumos: what an average week uses vs what is in stock.
  class WeeklyForecast
    WEEKS = 8
    DAY_NAMES = %w[domingo lunes martes miércoles jueves viernes sábado].freeze

    attr_reader :today, :week_start, :weeks, :history_days

    def initialize(today: Time.zone.today, weeks: WEEKS)
      @today = today
      @weeks = weeks
      @week_start = today.beginning_of_week(:monday)
    end

    def call
      first_sale = sales.minimum(:completed_at)&.to_date
      hist_from = [ week_start - weeks.weeks, first_sale || week_start ].max
      @history_days = (hist_from...week_start).to_a
      history = sales.where(completed_at: hist_from.beginning_of_day...week_start.beginning_of_day)
                     .includes(order_items: :product).to_a
      current = sales.where(completed_at: week_start.beginning_of_day..today.end_of_day)
                     .includes(order_items: :product).to_a

      days = build_days(history, current)
      {
        days: days,
        estimate: days.sum { |d| d[:estimate] },
        estimate_orders: days.sum { |d| d[:estimate_orders] },
        actual: days.sum { |d| d[:actual] },
        projected: days.sum { |d| d[:projected] },
        history_weeks: (history_days.size / 7.0).round(1),
        past_weeks: past_weeks,
        products: products(history, current),
        insumos: insumos
      }
    end

    private

    # Paid sales: cortesías bring no money and refunds are not sales.
    def sales
      Order.completed.where("payment_method IS NULL OR payment_method != ?", "cortesía")
    end

    def build_days(history, current)
      by_day = history.group_by { |o| o.completed_at.to_date }
      now_by_day = current.group_by { |o| o.completed_at.to_date }
      (0..6).map do |i|
        date = week_start + i
        same = history_days.select { |d| d.wday == date.wday }
        n = same.size
        revenue = same.sum { |d| Array(by_day[d]).sum { |o| o.total.to_d } }
        orders  = same.sum { |d| Array(by_day[d]).size }
        estimate = n.positive? ? (revenue / n).round(2) : 0.to_d
        actual = Array(now_by_day[date]).sum { |o| o.total.to_d }
        projected =
          if date < today then actual
          elsif date == today then [ actual, estimate ].max
          else estimate
          end
        { date: date, name: DAY_NAMES[date.wday], samples: n, estimate: estimate,
          estimate_orders: n.positive? ? (orders.to_d / n).round(1) : 0,
          actual: actual, actual_orders: Array(now_by_day[date]).size,
          projected: projected, past: date < today, today: date == today }
      end
    end

    # Totals of the last weeks, newest first, to compare.
    def past_weeks
      (1..weeks).filter_map do |k|
        from = week_start - k.weeks
        total = sales.where(completed_at: from.beginning_of_day...(from + 7).beginning_of_day).sum(:total).to_d
        next if total.zero? && k > 1
        { from: from, to: from + 6, total: total }
      end
    end

    def products(history, current)
      per_week = [ history_days.size / 7.0, 1 ].max
      units = Hash.new(0)
      amount = Hash.new(0.to_d)
      history.each do |o|
        o.order_items.each do |it|
          next unless it.product
          units[it.product] += it.quantity.to_i
          amount[it.product] += it.line_total.to_d
        end
      end
      now = Hash.new(0)
      current.each { |o| o.order_items.each { |it| now[it.product] += it.quantity.to_i if it.product } }

      (units.keys | now.keys).map do |p|
        { product: p, estimate: (units[p] / per_week).round(1), amount: (amount[p] / per_week).round(2),
          actual: now[p] }
      end.sort_by { |r| [ -r[:estimate], -r[:actual], r[:product].name ] }
    end

    # Stock estimate for every insumo: use per day and per week (real
    # deductions of the last 4 weeks), what there should be (week + mínimo),
    # what there is, the gap and what to order. Short ones first.
    def insumos
      daily = Inventory::Usage.daily
      days = Inventory::Usage.coverage_days
      Ingredient.active.map do |ing|
        per_day = daily[ing.id].to_d
        target = Inventory::Usage.target_stock(ing, per_day: per_day, days: days)
        stock = ing.stock.to_d
        status =
          if per_day.zero? && ing.min_stock.to_d.zero? then :sin_datos
          elsif stock < target then :falta
          else :ok
          end
        { ingredient: ing, per_day: per_day, week: (per_day * days).round(2), target: target.round(2),
          stock: stock, gap: (stock - target).round(2), status: status, days_left: per_day.positive? ? (stock / per_day).floor : nil,
          suggestion: (status == :falta ? Inventory::Usage.order_suggestion(ing, per_day: per_day) : nil) }
      end.sort_by do |r|
        [ { falta: 0, ok: 1, sin_datos: 2 }[r[:status]], r[:days_left] || 9999, r[:ingredient].name.downcase ]
      end
    end
  end
end
