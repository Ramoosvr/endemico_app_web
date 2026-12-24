module Inventory
  # How much of each insumo is really used, from the inventory movements
  # (ventas, preparación and pruebas, minus devoluciones), and how much to order.
  module Usage
    DAYS = 28
    KINDS = %w[venta produccion devolucion prueba].freeze
    UNIT_FACTOR = { %w[kg g] => 1000, %w[g kg] => 0.001, %w[l ml] => 1000, %w[ml l] => 0.001 }.freeze

    module_function

    # { ingredient_id => average used per day } over the last `days` days, or
    # since the first sale when the POS has less history than that.
    # `hours` (e.g. 14..23) counts only what was used at those store hours.
    def daily(ids = nil, days: DAYS, now: Time.current, hours: nil)
      since = now - days.days
      first = InventoryMovement.where(kind: "venta").minimum(:created_at)
      return {} if first.nil?
      span = ((now - [ since, first ].max) / 1.day).clamp(1, days)

      scope = InventoryMovement.where(kind: KINDS, created_at: since..now)
      scope = scope.where(ingredient_id: ids) if ids
      totals =
        if hours
          scope.pluck(:ingredient_id, :quantity, :created_at).each_with_object(Hash.new(0.to_d)) do |(id, qty, at), h|
            h[id] += qty.to_d if hours.cover?(at.in_time_zone.hour)
          end
        else
          scope.group(:ingredient_id).sum(:quantity)
        end
      totals.transform_values { |q| [ -q.to_d / span.to_d, 0.to_d ].max }
    end

    # { ingredient_id => average used on that weekday } (0 = domingo) over
    # the last `weeks` weeks, counting only that weekday's dates since the
    # first sale. Empty when there is no history yet. `hours` as in daily.
    def weekday(wday, weeks: 4, now: Time.current, hours: nil)
      first = InventoryMovement.where(kind: "venta").minimum(:created_at)
      return {} if first.nil?
      since = [ now - weeks.weeks, first ].max.in_time_zone.to_date
      dates = (since...now.in_time_zone.to_date).select { |d| d.wday == wday }
      return {} if dates.empty?

      totals = Hash.new(0.to_d)
      InventoryMovement.where(kind: KINDS, created_at: since.beginning_of_day...now.in_time_zone.to_date.beginning_of_day)
                       .pluck(:ingredient_id, :quantity, :created_at).each do |id, qty, at|
        local = at.in_time_zone
        next unless local.to_date.wday == wday
        next if hours && !hours.cover?(local.hour)
        totals[id] -= qty.to_d
      end
      totals.transform_values { |q| [ q / dates.size, 0.to_d ].max }
    end

    # How much there should be: what `coverage_days` days use, plus the
    # mínimo as a cushion so the last day doesn't hit zero. With no usage
    # yet, twice the mínimo.
    def target_stock(ing, per_day:, days: coverage_days)
      per_day.to_d.positive? ? per_day.to_d * days + ing.min_stock.to_d : ing.min_stock.to_d * 2
    end

    def coverage_days = [ Setting.get(:coverage_days).to_i, 1 ].max

    # What to order of an insumo: up to target_stock, rounded up to whole
    # packages when the package size is known. nil when nothing is needed.
    def order_suggestion(ing, stock: ing.stock, per_day: nil)
      per_day ||= daily([ ing.id ])[ing.id].to_d
      days = coverage_days
      target = target_stock(ing, per_day: per_day, days: days)
      need = target - stock.to_d
      return nil unless need.positive?

      pkg = package_in_unit(ing)
      packages = pkg ? (need / pkg).ceil : nil
      { quantity: packages ? packages * pkg : need.ceil(2), packages: packages, package: pkg,
        per_day: per_day, days: days }
    end

    # Package size expressed in the insumo's own unit (a 1 kg bag of a "g"
    # insumo -> 1000), or nil when unknown.
    def package_in_unit(ing)
      size = ing.package_size.to_d
      return nil unless size.positive?
      unit = Matriz::Sync::UNIT_MAP[ing.package_unit.to_s.strip.downcase] || ing.unit
      return size if unit == ing.unit
      factor = UNIT_FACTOR[[ unit, ing.unit ]]
      factor ? size * factor : nil
    end
  end
end
