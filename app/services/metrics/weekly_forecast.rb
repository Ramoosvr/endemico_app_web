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

    # Insumos whose average week of use is more than what is in stock.
    def insumos
      daily = Inventory::Usage.daily
      return [] if daily.empty?
      Ingredient.active.where(id: daily.keys).map do |ing|
        week = (daily[ing.id] * 7).round(2)
        next if week.zero?
        { ingredient: ing, week: week, stock: ing.stock.to_d, short: ing.stock.to_d < week,
          suggestion: Inventory::Usage.order_suggestion(ing, per_day: daily[ing.id]) }
      end.compact.sort_by { |r| [ r[:short] ? 0 : 1, r[:stock] / r[:week] ] }
    end
  end
end
