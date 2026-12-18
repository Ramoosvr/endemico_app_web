# Procesos › Almacén: un conteo de stock de un día.
#   diario   = lunes a sábado, solo los insumos marcados "Conteo diario".
#   completo = domingo, todos los insumos activos.
# Cada línea guarda lo que decía el POS en el momento de contar ese insumo,
# así una venta que entra mientras cuentan no sale como diferencia falsa.
# Al cerrar, cada diferencia se aplica: lo que falta va a merma (con motivo)
# y lo que sobra queda como ajuste a favor. Nunca toca ventas ni cortes.
class StockCount < ApplicationRecord
  KINDS = { "diario" => "Conteo diario", "completo" => "Inventario completo" }.freeze
  # Diego (13 dic): sin hora límite en el día, pero el día cierra a las 11 PM.
  CLOSES_AT_HOUR = 23
  NOTE_PREFIX = "Conteo de almacén".freeze

  belongs_to :barista, optional: true
  belongs_to :user, optional: true
  belongs_to :closed_by, class_name: "User", optional: true
  has_many :lines, class_name: "StockCountLine", dependent: :destroy

  validates :kind, inclusion: { in: KINDS.keys }
  validates :day, uniqueness: { scope: :kind }

  scope :closed, -> { where(status: "cerrado") }
  scope :recent, -> { order(day: :desc, id: :desc) }

  def self.kind_for(day) = day.sunday? ? "completo" : "diario"

  def self.for_day(day = Date.current)
    find_by(day: day, kind: kind_for(day))
  end

  def self.deadline_for(day) = Time.zone.local(day.year, day.month, day.day, CLOSES_AT_HOUR)

  # El de hoy, si todavía se puede contar (antes de las 11 PM).
  def self.open_today!(user:, barista: nil, now: Time.current)
    day = now.to_date
    raise ClosedDay if now >= deadline_for(day)
    find_or_create_by!(day: day, kind: kind_for(day)) do |c|
      c.user = user
      c.barista = barista
    end
  rescue ActiveRecord::RecordNotUnique
    for_day(day)
  end

  class ClosedDay < StandardError; end

  # Embotellados y postres se cuentan en el corte de caja: aquí no se repiten.
  def self.corte_codes = CashCount::STOCK_COUNT_CODES

  # Lo que se cuenta, en orden.
  def self.items_for(kind)
    scope = Ingredient.active.where.not(external_id: corte_codes)
    if kind == "diario"
      scope.where(daily_count: true).order(:daily_count_position, :id).to_a
    else
      scope.by_section.to_a
    end
  end

  def items = @items ||= self.class.items_for(kind)

  def label = KINDS[kind]
  def closed? = status == "cerrado"
  def deadline = self.class.deadline_for(day)
  def countable?(now = Time.current) = !closed? && day == now.to_date && now < deadline

  def lines_by_ingredient = @lines_by_ingredient ||= lines.index_by(&:ingredient_id)
  def counted_count = items.count { |i| lines_by_ingredient.key?(i.id) }
  def total = items.size
  def percent = total.zero? ? 0 : (counted_count * 100.0 / total).round
  def complete? = total.positive? && counted_count == total
  def pending_items = items.reject { |i| lines_by_ingredient.key?(i.id) }

  # Diferencias que piden motivo (fuera de tolerancia).
  def lines_needing_reason = lines.includes(:ingredient).select(&:needs_reason?)
  def missing_reasons = lines_needing_reason.select { |l| l.reason.blank? }

  def reset_cache!
    @items = @lines_by_ingredient = nil
    lines.reset
    self
  end

  # Aplica todas las diferencias y cierra. Devuelve errores (vacío = cerrado).
  def close!(user:)
    reset_cache!
    errors = []
    errors << "Faltan #{total - counted_count} insumos por contar." unless complete?
    errors << "Falta el motivo de #{missing_reasons.size} diferencias." if missing_reasons.any?
    errors << "Este conteo ya está cerrado." if closed?
    return errors if errors.any?

    transaction do
      lock!
      raise ActiveRecord::Rollback if closed?
      lines.includes(:ingredient).each { |line| line.apply!(user: user, count: self) }
      update!(status: "cerrado", closed_at: Time.current, closed_by: user, items_total: total,
              merma_value: lines.reload.where("value < 0").sum(:value).abs)
    end
    Almacen::Bot.closed(self)
    []
  end

  # Estado de cada día de la semana (lunes a domingo) para la tira L M M J V S D.
  # :hecho, :incompleto (se empezó y no se cerró), :falto, :pendiente (hoy) o :futuro.
  # Cada día trae su conteo (si hubo) para poder abrir el desglose.
  def self.week_status(today = Date.current)
    monday = today.beginning_of_week(:monday)
    days = (0..6).map { |i| monday + i }
    counts = where(day: days).to_a.select { |c| c.kind == kind_for(c.day) }.index_by(&:day)
    first = minimum(:day) || today
    days.map do |d|
      c = counts[d]
      started = c && c.lines.exists?
      over = d < today || (d == today && Time.current >= deadline_for(d))
      state =
        if c&.closed? then :hecho
        elsif started && over then :incompleto
        elsif d < first then :antes
        elsif over then :falto
        elsif d == today then :pendiente
        else :futuro
        end
      { day: d, kind: kind_for(d), state: state, count: c }
    end
  end
end
