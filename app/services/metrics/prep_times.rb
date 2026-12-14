# Cuánto tardan en salir las bebidas: de que se cobra el pedido (completed_at)
# a que la barra lo marca "Pedido hecho" en Pendientes (prepared_at).
#
# - Solo pedidos del POS cobrados (no devueltos) que traen al menos una bebida.
# - Se descartan los marcados con "Marcar todos" (varios pedidos con la misma
#   hora exacta de hecho) y los tiempos raros: menos de MIN_SECONDS (toque por
#   error) o más de MAX_SECONDS (se olvidó marcarlo).
# - Por bebida, el tiempo exacto sale de los pedidos de UNA sola bebida; los de
#   varias se muestran aparte como "en pedidos con más bebidas".
# - Turno: mañana si se cobró antes de las 14:00 (igual que el corte de caja).
# - Pedidos de la app: de "Preparando" a "Listo" (app_preparing_at → app_ready_at).
module Metrics
  class PrepTimes
    MIN_SECONDS = 15
    MAX_SECONDS = 30 * 60
    SHIFT_SPLIT_HOUR = 14
    SHIFTS = { "manana" => "Mañana", "tarde" => "Tarde" }.freeze
    BUCKETS = [ "1 bebida", "2 bebidas", "3 bebidas", "4 o más" ].freeze

    Sample = Struct.new(:order_id, :seconds, :shift, :day, :drinks, :drink_names, keyword_init: true)

    def initialize(from:, to:)
      @from = from.beginning_of_day
      @to = to.end_of_day
    end

    def call
      samples, discarded = pos_samples
      {
        from: @from.to_date, to: @to.to_date,
        all: stats(samples.map(&:seconds)),
        shifts: SHIFTS.to_h { |key, _| [ key, stats(samples.select { |s| s.shift == key }.map(&:seconds)) ] },
        buckets: buckets(samples),
        drinks: drinks(samples),
        days: days(samples),
        discarded: discarded,
        app: stats(app_seconds),
        on_shift: on_shift
      }
    end

    # Mediana, promedio, 90% y cuántos. nil si no hay datos.
    def self.stats(values)
      return { count: 0 } if values.empty?
      sorted = values.sort
      {
        count: sorted.size,
        median: percentile(sorted, 50),
        avg: sorted.sum.fdiv(sorted.size),
        p90: percentile(sorted, 90),
        fastest: sorted.first,
        slowest: sorted.last
      }
    end

    def self.percentile(sorted, pct)
      return sorted.first if sorted.size == 1
      rank = (pct / 100.0) * (sorted.size - 1)
      low = sorted[rank.floor]
      high = sorted[rank.ceil]
      low + (high - low) * (rank - rank.floor)
    end

    private

    def stats(values) = self.class.stats(values)

    def pos_orders
      Order.completed.where(source: "pos")
           .where(completed_at: @from..@to)
           .where.not(prepared_at: nil)
    end

    # [muestras válidas, { bulk:, too_fast:, too_slow: }]
    def pos_samples
      orders = pos_orders.includes(order_items: :product).to_a
      bulk_marks = orders.group_by(&:prepared_at).select { |_, os| os.size > 1 }.keys.to_set
      discarded = { bulk: 0, too_fast: 0, too_slow: 0 }

      samples = orders.filter_map do |o|
        drink_items = o.order_items.select { |i| i.product&.kind == "bebida" }
        next if drink_items.empty?
        if bulk_marks.include?(o.prepared_at)
          discarded[:bulk] += 1
          next
        end
        seconds = (o.prepared_at - o.completed_at).to_f
        if seconds < MIN_SECONDS
          discarded[:too_fast] += 1
          next
        elsif seconds > MAX_SECONDS
          discarded[:too_slow] += 1
          next
        end
        local = o.completed_at.in_time_zone
        Sample.new(
          order_id: o.id, seconds: seconds, day: local.to_date,
          shift: local.hour < SHIFT_SPLIT_HOUR ? "manana" : "tarde",
          drinks: drink_items.sum(&:quantity),
          drink_names: drink_items.map { |i| i.product.name }.uniq
        )
      end
      [ samples, discarded ]
    end

    def buckets(samples)
      BUCKETS.each_with_index.map do |label, idx|
        group = samples.select { |s| idx == 3 ? s.drinks >= 4 : s.drinks == idx + 1 }
        { label: label, stats: stats(group.map(&:seconds)) }
      end
    end

    # Por bebida: exacto (pedido de una sola bebida) y en pedidos con más bebidas.
    def drinks(samples)
      solo = Hash.new { |h, k| h[k] = [] }
      shared = Hash.new { |h, k| h[k] = [] }
      solo_shift = Hash.new { |h, k| h[k] = Hash.new { |hh, kk| hh[kk] = [] } }
      samples.each do |s|
        if s.drinks == 1
          name = s.drink_names.first
          solo[name] << s.seconds
          solo_shift[name][s.shift] << s.seconds
        else
          s.drink_names.each { |name| shared[name] << s.seconds }
        end
      end
      (solo.keys | shared.keys).map do |name|
        {
          name: name,
          solo: stats(solo[name]),
          solo_shifts: SHIFTS.keys.to_h { |k| [ k, stats(solo_shift[name][k]) ] },
          shared: stats(shared[name])
        }
      end.sort_by { |r| [ -r[:solo][:count], -r[:shared][:count], r[:name] ] }
    end

    def days(samples)
      samples.group_by(&:day).sort.reverse.map do |day, group|
        {
          day: day,
          shifts: SHIFTS.keys.to_h { |k| [ k, stats(group.select { |s| s.shift == k }.map(&:seconds)) ] },
          all: stats(group.map(&:seconds))
        }
      end
    end

    def app_seconds
      Order.from_app.where.not(status: "refunded")
           .where(app_preparing_at: @from..@to)
           .where.not(app_ready_at: nil)
           .pluck(:app_preparing_at, :app_ready_at)
           .map { |start, ready| (ready - start).to_f }
           .select { |s| s.between?(MIN_SECONDS, MAX_SECONDS) }
    end

    # Quién checó entrada en cada turno del rango: { "manana" => [["Ivette", 3], ...] }.
    def on_shift
      punches = AttendancePunch.where(kind: "entrada", day: @from.to_date..@to.to_date).includes(:barista)
      SHIFTS.keys.to_h do |key|
        names = punches.select { |p| p.shift == key }
                       .group_by { |p| p.barista&.name.to_s }
                       .reject { |name, _| name.blank? }
                       .map { |name, ps| [ name, ps.map(&:day).uniq.size ] }
                       .sort_by { |name, n| [ -n, name ] }
        [ key, names ]
      end
    end
  end
end
