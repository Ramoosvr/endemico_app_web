# Un conteo del corte de caja que no coincidió con el sistema.
#   intento     → se tocó Guardar y no cuadró (queda para ver quién adivina)
#   pendiente   → ya recontaron y le pidieron autorización a Bedelia (Slack)
#   autorizado  → se aceptó: el stock se ajustó a lo contado
#   rechazado   → se pidió contar otra vez
#   reemplazado → la barista pidió otra autorización con un conteo nuevo
class StockCountAttempt < ApplicationRecord
  STATUSES = %w[intento pendiente autorizado rechazado reemplazado].freeze
  REASON_MIN = 5

  class Stale < StandardError; end
  # Cambió el inventario de esa pieza después del conteo.
  class Moved < Stale; end

  belongs_to :user

  validates :kind, inclusion: { in: CashCount::KINDS }
  validates :shift, inclusion: { in: CashCount::SHIFTS }, allow_nil: true
  validates :status, inclusion: { in: STATUSES }
  validates :rows, presence: true
  validates :reason, length: { minimum: REASON_MIN, message: "Escribe por qué no cuadra el stock" }, if: -> { status == "pendiente" }

  scope :pending, -> { where(status: "pendiente") }
  scope :recent,  -> { order(created_at: :desc, id: :desc) }

  # Solo las piezas que no coincidieron.
  def self.log!(cash_count)
    create!(user: cash_count.user, kind: cash_count.kind, shift: cash_count.shift, rows: cash_count.stock_mismatches)
  end

  # Solo hay una autorización pendiente a la vez: la última reemplaza a la otra.
  def self.request!(cash_count, reason:)
    transaction do
      attempt = create!(user: cash_count.user, kind: cash_count.kind, shift: cash_count.shift,
                        rows: cash_count.stock_mismatches, status: "pendiente", reason: reason.to_s.strip.truncate(300))
      pending.where.not(id: attempt.id).update_all(status: "reemplazado", updated_at: Time.current)
      attempt
    end
  end

  # La pendiente, o la última resuelta hoy: lo que ve la barista en el corte.
  def self.current_for_corte
    pending.recent.first || where(status: %w[autorizado rechazado], resolved_at: Time.current.all_day).order(:resolved_at).last
  end

  def pending? = status == "pendiente"

  # Mueve el stock por la diferencia que había al contar, así lo vendido
  # después sigue descontado. Si después del conteo alguien registró una
  # merma, entrada o ajuste de esa pieza, ya no se sabe qué falta: se recuenta.
  # by: nombre de quien autoriza; user: su usuario del POS, si tiene.
  def authorize!(by:, user: nil)
    counter = self.user
    with_lock do
      raise Stale, "Esta autorización ya se resolvió." unless pending?
      ingredients = Ingredient.where(external_id: rows.map { |r| r["code"] }).index_by(&:external_id)
      moved = InventoryMovement.where(ingredient_id: ingredients.values.map(&:id)).where.not(kind: "venta")
                               .where("created_at > ?", created_at).includes(:ingredient).map { |m| m.ingredient.name }.uniq
      raise Moved, "Después del conteo se registró un movimiento de #{moved.to_sentence}. Tienen que contar otra vez." if moved.any?

      rows.each do |r|
        ing = ingredients[r["code"]] or next
        ing.apply_movement!(r["counted"].to_d - r["system"].to_d, kind: "ajuste", user: user,
                            note: "#{CashCount::STOCK_ADJUST_NOTE}: sistema #{self.class.qty(r['system'])}, contado #{r['counted']}. Contó #{counter.name}, autorizó #{by}. Motivo: #{reason.truncate(150)}")
      end
      update!(status: "autorizado", resolved_by: by, resolved_at: Time.current)
    end
  end

  def reject!(by:)
    with_lock do
      raise Stale, "Esta autorización ya se resolvió." unless pending?
      update!(status: "rechazado", resolved_by: by, resolved_at: Time.current)
    end
  end

  # Lo que la misma pieza tuvo en los intentos de ese día, para ver si adivinan.
  def earlier_tries
    @earlier_tries ||= self.class.where(kind: kind, shift: shift, created_at: created_at.beginning_of_day...created_at).order(:id).to_a
  end

  def corte_label = "#{kind == 'apertura' ? 'Entrada' : 'Cierre'} · #{shift == 'manana' ? 'Mañana' : 'Tarde'}"
  def detail = self.class.detail(rows)

  # "Coca: sistema 33, contado 32 (falta 1)"
  def self.detail(rows)
    rows.map do |r|
      delta = r["counted"].to_d - r["system"].to_d
      "#{r['name']}: sistema #{qty(r['system'])}, contado #{r['counted']} (#{delta.positive? ? 'sobra' : 'falta'} #{qty(delta.abs)})"
    end.join("; ")
  end

  def self.qty(number) = number.to_d.to_s("F").sub(/\.0+\z/, "")
end
