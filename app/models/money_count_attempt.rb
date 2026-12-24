# Un corte de caja cuyo dinero no coincidió con el sistema (hermano de
# StockCountAttempt, que es lo mismo para las piezas):
#   intento     → se tocó Guardar y no cuadró
#   pendiente   → ya recontaron y le pidieron autorización a Bedelia (Slack)
#   autorizado  → ese corte se puede guardar con esa diferencia
#   rechazado   → se pidió contar otra vez
#   reemplazado → la barista pidió otra autorización con un conteo nuevo
class MoneyCountAttempt < ApplicationRecord
  STATUSES = %w[intento pendiente autorizado rechazado reemplazado].freeze
  REASON_MIN = 5
  NAMES = { "efectivo" => "Efectivo", "dolares" => "Dólares", "tarjeta" => "Tarjeta" }.freeze

  class Stale < StandardError; end

  belongs_to :user
  belongs_to :cash_count, optional: true

  validates :kind, inclusion: { in: CashCount::KINDS }
  validates :shift, inclusion: { in: CashCount::SHIFTS }, allow_nil: true
  validates :status, inclusion: { in: STATUSES }
  validates :rows, presence: true
  validates :reason, length: { minimum: REASON_MIN, message: "Escribe por qué no cuadra el dinero" }, if: -> { status == "pendiente" }

  scope :pending, -> { where(status: "pendiente") }
  scope :recent,  -> { order(created_at: :desc, id: :desc) }

  def self.log!(count)
    create!(user: count.user, kind: count.kind, shift: count.shift, rows: count.money_mismatches)
  end

  # Solo hay una autorización pendiente a la vez: la última reemplaza a la otra.
  def self.request!(count, reason:)
    transaction do
      attempt = create!(user: count.user, kind: count.kind, shift: count.shift, rows: count.money_mismatches,
                        status: "pendiente", reason: reason.to_s.strip.truncate(300))
      pending.where.not(id: attempt.id).update_all(status: "reemplazado", updated_at: Time.current)
      attempt
    end
  end

  # Autorizadas después del corte anterior y que todavía no se usan.
  def self.usable(kind, since:)
    scope = where(status: "autorizado", kind: kind, cash_count_id: nil)
    scope = scope.where("created_at > ?", since) if since
    scope.recent
  end

  # La última que pidieron para este corte: lo que ve la barista.
  def self.current_for(kind, since:)
    scope = where(kind: kind, cash_count_id: nil, status: %w[pendiente autorizado rechazado])
    scope = scope.where("created_at > ?", since) if since
    scope.recent.first
  end

  def pending? = status == "pendiente"

  # Se autoriza la diferencia, no el total: si mientras tanto venden algo, la
  # diferencia es la misma y la autorización sigue sirviendo.
  def covers?(mismatches)
    mine = self.class.deltas(rows)
    theirs = self.class.deltas(mismatches)
    (mine.keys | theirs.keys).all? { |k| (mine[k].to_d - theirs[k].to_d).abs < CashCount::CENTS }
  end

  def authorize!(by:) = resolve!("autorizado", by)
  def reject!(by:) = resolve!("rechazado", by)

  def earlier_tries
    @earlier_tries ||= self.class.where(kind: kind, shift: shift, created_at: created_at.beginning_of_day...created_at).order(:id).to_a
  end

  def corte_label = "#{kind == 'apertura' ? 'Entrada' : 'Cierre'} · #{shift == 'manana' ? 'Mañana' : 'Tarde'}"
  def detail = self.class.detail(rows)
  def deltas = self.class.deltas(rows)

  def self.deltas(rows) = rows.to_h { |r| [ r["key"], r["counted"].to_d - r["system"].to_d ] }

  # "Efectivo: debe haber $2,400.00, contaron $1,900.00 (faltan $500.00)"
  def self.detail(rows)
    rows.map do |r|
      delta = r["counted"].to_d - r["system"].to_d
      money = ->(v) { "#{'US' if r['key'] == 'dolares'}$#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', v))}" }
      "#{NAMES[r['key']]}: debe haber #{money.(r['system'].to_d)}, contaron #{money.(r['counted'].to_d)} (#{delta.positive? ? 'sobran' : 'faltan'} #{money.(delta.abs)})"
    end.join("; ")
  end

  private

  def resolve!(status, by)
    with_lock do
      raise Stale, "Esta autorización ya se resolvió." unless pending?
      update!(status: status, resolved_by: by, resolved_at: Time.current)
    end
  end
end
