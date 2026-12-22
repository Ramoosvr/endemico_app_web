# Merma real de un día, una semana o un mes: solo lo que se tiró, caducó o se
# desperdició. Lo que faltó al contar, los errores de registro y las cortesías van aparte.
class MermaReal
  PERIODS = { "dia" => "Día", "semana" => "Semana", "mes" => "Mes" }.freeze
  MONTHS = %w[enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre].freeze
  DAYS = %w[domingo lunes martes miércoles jueves viernes sábado].freeze
  # El pan dulce se ve junto: por pieza se pierde de vista que es lo que más se tira.
  BREAD = /\A(pan dulce|dona |bisquet|mini chocolat)/i

  TOP = 6

  # Un renglón: una merma, un sándwich preparado que no se vendió o una corrección.
  Entry = Struct.new(:day, :group, :name, :amount, :quantity, :value, :why, :who, :verdict, :merma, :ingredient_id, keyword_init: true) do
    def real? = verdict == "real"
  end
  # Una parte del periodo (un día de la semana, una semana del mes).
  Part = Struct.new(:label, :date, :period, :value, keyword_init: true)

  attr_reader :period, :date, :first, :last

  def initialize(period: "mes", date: Date.current)
    @period = PERIODS.key?(period) ? period : "mes"
    @date = date
    @first, @last = case @period
    when "dia"    then [ date, date ]
    when "semana" then [ date.beginning_of_week, date.end_of_week ]
    else               [ date.beginning_of_month, date.end_of_month ]
    end
  end

  def entries = @entries ||= (merma_entries + prepared_entries + correction_entries).sort_by { |e| [ e.day, e.value ] }.reverse
  def real_entries = entries.select(&:real?)
  def real = real_entries.sum(0.to_d, &:value)
  def total(verdict) = entries.select { |e| e.verdict == verdict }.sum(0.to_d, &:value)

  # [[producto, pesos, renglones], …] de mayor a menor.
  def by_product = @by_product ||= grouped(real_entries)

  # Lo que no se tiró, pero salió más de lo que pide la receta.
  def over_use = @over_use ||= OverUse.new(first..last)

  # Lo que faltó al contar y las recetas no explican: no se anotó o se contó mal.
  def missing = @missing ||= grouped(entries.select { |e| e.verdict == "sin_explicar" && !used_more?(e) })
  def missing_total = missing.sum(0.to_d) { |_, v, _| v }

  # Las semanas del mes o los días de la semana, sin lo que todavía no llega.
  def parts
    return [] if period == "dia"
    today = Date.current
    by_day = real_entries.group_by(&:day).transform_values { |l| l.sum(0.to_d, &:value) }
    days = (first..last).reject { |d| d > today }
    if period == "semana"
      days.map { |d| Part.new(label: "#{DAYS[d.wday].capitalize} #{d.day}", date: d, period: "dia", value: by_day.fetch(d, 0.to_d)) }
    else
      days.group_by(&:beginning_of_week).map do |_, ds|
        Part.new(label: self.class.span(ds.first, [ ds.last.end_of_week, last ].min), date: ds.first, period: "semana",
                 value: ds.sum(0.to_d) { |d| by_day.fetch(d, 0.to_d) })
      end
    end
  end

  def sales = @sales ||= Order.completed.where(completed_at: time_range).sum(:total).to_d
  def share = sales.positive? ? (real / sales * 100).round(1) : nil

  def label
    case period
    when "dia"    then "#{DAYS[date.wday].capitalize} #{date.day} de #{MONTHS[date.month - 1]}"
    when "semana" then self.class.span(first, last)
    else               "#{MONTHS[date.month - 1].capitalize} #{date.year}"
    end
  end

  def previous_date = period == "mes" ? date.prev_month : date - (period == "semana" ? 7 : 1)
  def next_date
    d = period == "mes" ? date.next_month.beginning_of_month : (period == "semana" ? first + 7 : date + 1)
    d unless d > Date.current
  end

  # "14–20 dic", "30 nov–6 dic"
  def self.span(from, to)
    mon = ->(d) { MONTHS[d.month - 1].first(3) }
    return "#{from.day} #{mon.(from)}" if from == to
    from.month == to.month ? "#{from.day}–#{to.day} #{mon.(to)}" : "#{from.day} #{mon.(from)}–#{to.day} #{mon.(to)}"
  end

  private

  # Ya está en "se usó de más": no se repite en lo que faltó.
  def used_more?(entry)
    entry.merma ? over_use.merma_ids.include?(entry.merma.id) : over_use.explains?(entry.ingredient_id, entry.day)
  end

  # [[producto, pesos, renglones], …] de mayor a menor.
  def grouped(list)
    list.group_by(&:group).map { |name, l| [ name, l.sum(0.to_d, &:value), l ] }.sort_by { |_, v, _| -v }
  end

  def amount_text(amount, ingredient) = "#{amount.to_f.round(2).to_s.delete_suffix('.0')} #{ingredient.unit}"
  def time_range = first.in_time_zone.beginning_of_day..last.in_time_zone.end_of_day
  def group_for(ing) = ing.renews? || ing.name.match?(BREAD) ? "Pan dulce y donas" : ing.name

  def merma_entries
    Merma.where(created_at: time_range).includes(:ingredient, :user).map do |m|
      why = m.reason.present? && m.reason != m.motive ? m.reason.delete_prefix("#{m.motive}: ") : nil
      Entry.new(day: m.created_at.in_time_zone.to_date, group: group_for(m.ingredient), name: m.ingredient.name,
                amount: amount_text(m.amount, m.ingredient), quantity: m.amount, value: m.cost.to_d,
                why: [ m.motive, why ].compact.join(" · "), who: m.user&.name, verdict: m.verdict_key, merma: m)
    end
  end

  def prepared_entries
    PreparedWaste.where(created_at: time_range).includes(:product, :user).map do |w|
      Entry.new(day: w.created_at.in_time_zone.to_date, group: "#{w.product.name} preparado", name: w.product.name,
                amount: "#{w.quantity} pza", quantity: w.quantity, value: w.value.to_d, why: w.reason, who: w.user&.name, verdict: "real")
    end
  end

  def correction_entries
    MermaCorrection.where(day: first..last).includes(:ingredient).map do |c|
      Entry.new(day: c.day, group: group_for(c.ingredient), name: c.ingredient.name,
                amount: (amount_text(c.amount, c.ingredient) if c.amount), quantity: c.amount, value: c.value.to_d, why: c.note, verdict: c.verdict, ingredient_id: c.ingredient_id)
    end
  end
end
