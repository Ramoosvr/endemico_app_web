# Un insumo contado dentro de un StockCount.
class StockCountLine < ApplicationRecord
  belongs_to :stock_count
  belongs_to :ingredient
  belongs_to :barista, optional: true
  belongs_to :user, optional: true
  belongs_to :merma, optional: true
  belongs_to :inventory_movement, optional: true

  validates :counted_qty, numericality: { greater_than_or_equal_to: 0 }

  # Diego (21 dic): ya no existe "No sé". Si ningún motivo aplica, "Otro" pide
  # escribir qué pasó.
  OTHER = "Otro".freeze
  OTHER_MIN = 5
  SHORT_REASONS = [ "Regalado sin cobrar", "Se cayó o derramó", "Caducó o se echó a perder",
                    "Error al preparar", "Prueba o capacitación", "Se contó mal antes", OTHER ].freeze
  EXTRA_REASONS = [ "Llegó y no se registró", "Se contó mal antes", "Otro" ].freeze
  WITHIN_TOLERANCE = "Diferencia de conteo".freeze

  def diff = counted_qty.to_d - system_qty.to_d
  def tolerance = ingredient.count_tolerance.to_d
  def matches? = diff.zero?
  def needs_reason? = diff.abs > tolerance
  def short? = diff.negative?
  # Pan dulce (se renueva cada N días): también "Pan de 2–3 días".
  PAN_REASON = "Pan de 2–3 días".freeze
  def reasons
    return EXTRA_REASONS unless short?
    ingredient.renews? ? [ PAN_REASON ] + SHORT_REASONS : SHORT_REASONS
  end
  # Motivo que sí cuenta: uno de la lista, u "Otro: <qué pasó>" cuando falta.
  # Un "No sé" de antes ya no vale: hay que elegir otro para poder guardar.
  def reason_ok?
    return false if reason.blank?
    return reasons.include?(reason) unless short?
    return other_detail.length >= OTHER_MIN if reason.start_with?("#{OTHER}:")
    reason != OTHER && reasons.include?(reason)
  end
  def other? = short? && reason.to_s.start_with?("#{OTHER}:")
  def other_detail = reason.to_s.delete_prefix("#{OTHER}:").strip

  def estimated_value = (diff * ingredient.effective_unit_cost.to_d).round(2)

  # Es mucha diferencia: el POS pide volver a contar una vez antes de aceptarla.
  def self.suspicious?(ingredient, system, counted)
    d = counted.to_d - system.to_d
    return false if d.abs <= ingredient.count_tolerance.to_d
    value = (d.abs * ingredient.effective_unit_cost.to_d)
    value > 200 || (system.to_d.positive? && d.abs > system.to_d / 2)
  end

  # Aplica la diferencia al stock. Falta → merma; sobra → ajuste.
  def apply!(user:, count:)
    return if applied_at.present? || diff.zero?
    why = needs_reason? ? reason.presence || "Sin motivo" : WITHIN_TOLERANCE
    note = "#{StockCount::NOTE_PREFIX} (#{count.kind} #{count.day.strftime('%d/%m')}): #{why}"
    if short?
      m = Merma.create!(ingredient: ingredient, user: user, amount: -diff, reason: note)
      update!(merma: m, value: -m.cost, applied_at: Time.current)
    else
      mv = ingredient.apply_movement!(diff, kind: "ajuste", user: user, note: note)
      update!(inventory_movement: mv, value: estimated_value, applied_at: Time.current)
    end
  end
end
