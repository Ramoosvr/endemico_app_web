# Devolución de un proveedor: nos regresa dinero de un pago (todo o una parte),
# p. ej. porque se le regresó mercancía o se le pagó de más.
# El dinero entra a donde corresponde (por defecto, de donde salió el pago):
#   - sobres: regresa a los sobres (a la semana del pago si fue de sobres).
#   - efectivo: entra a la caja; en el corte se cuenta junto con lo demás.
#   - transferencia / tarjeta: regresa a la cuenta; solo queda registrado.
# Cuenta como ingreso en Ingresos y egresos y baja lo pagado en el cuadre.
class SupplierRefund < ApplicationRecord
  RETURNED_TO = {
    "sobres" => "A los sobres (dinero semanal)",
    "efectivo" => "A la caja (efectivo)",
    "transferencia" => "A la cuenta (transferencia)",
    "tarjeta" => "A la tarjeta"
  }.freeze

  belongs_to :supplier_payment
  belongs_to :user
  belongs_to :annulled_by_user, class_name: "User", optional: true

  scope :live, -> { where(annulled_at: nil) }
  scope :recent, -> { order(created_at: :desc) }

  validate :valid_refund, on: :create
  before_create :assign_envelope_week
  has_many :envelope_draws, as: :drawable, dependent: :restrict_with_error
  after_create :return_to_envelopes, if: -> { returned_to == "sobres" }

  def annulled? = annulled_at.present?
  def returned_to_label = RETURNED_TO[returned_to] || "—"
  def supplier = supplier_payment&.supplier

  # Un error al registrarla: solo admin, con motivo. El dinero deja de contar.
  def annul!(by:, reason:)
    reason = reason.to_s.squish
    errors.add(:base, "Esta devolución ya estaba anulada") if annulled?
    errors.add(:base, "Escribe por qué se anula la devolución") if reason.blank?
    errors.add(:base, "El motivo es muy largo (máximo 300 letras)") if reason.length > 300
    return false if errors.any?
    transaction do
      update_columns(annulled_at: Time.current, annulled_by_user_id: by.id, annul_reason: reason, updated_at: Time.current)
      envelope_draws.live.update_all(released_at: Time.current, updated_at: Time.current)
    end
    true
  end

  # A qué sobre hay que meter el dinero: "2312-M-K7XM $80.00"
  def envelope_codes
    envelope_draws.select(&:live?).map { |d| "#{d.code} $#{format('%.2f', -d.amount)}" }.join(" + ")
  end

  private

  def assign_envelope_week
    return unless returned_to == "sobres"
    p = supplier_payment
    self.envelope_week = p.envelope_week if p.paid_with == "sobres"
    self.envelope_week ||= EnvelopeWeek.for(created_at || Time.current).start
  end

  # Regresa a los mismos sobres de los que salió el pago; si no se sabe cuáles
  # fueron, al más nuevo.
  def return_to_envelopes
    left = amount.to_d
    taken = EnvelopeDraw.live.where(drawable: supplier_payment).order(:id).map { |d| [ d.cash_count_id, d.amount.to_d ] }
    returned = EnvelopeDraw.live.where(drawable: supplier_payment.refunds.live.where.not(id: id)).group(:cash_count_id).sum(:amount)
    taken.each do |sobre_id, out|
      back = [ left, out + returned[sobre_id].to_d ].min
      next unless back.positive?
      envelope_draws.create!(cash_count_id: sobre_id, amount: -back)
      left -= back
    end
    return unless left.positive?
    newest = CashCount.cierres.where("cash_sobre > 0").order(:created_at).last
    envelope_draws.create!(cash_count: newest, amount: -left) if newest
  end

  def valid_refund
    p = supplier_payment
    self.reason = reason.to_s.squish
    errors.add(:base, "Elige a dónde regresa el dinero") unless RETURNED_TO.key?(returned_to)
    if reason.blank?
      errors.add(:base, "Escribe por qué nos devuelven (ej. se regresaron 5 conchas)")
    elsif reason.length > 300
      errors.add(:base, "El motivo es muy largo (máximo 300 letras)")
    end
    if p.nil?
      errors.add(:base, "No se encontró el pago")
    elsif p.annulled?
      errors.add(:base, "Ese pago está anulado")
    elsif amount.nil? || amount <= 0
      errors.add(:base, "Escribe cuánto nos devolvieron")
    elsif amount.to_d > p.refundable + 0.001
      errors.add(:base, "No puede ser más de lo que queda del pago ($#{format('%.2f', p.refundable)})")
    end
  end
end
