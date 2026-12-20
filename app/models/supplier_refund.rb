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
    update_columns(annulled_at: Time.current, annulled_by_user_id: by.id, annul_reason: reason, updated_at: Time.current)
    true
  end

  private

  def assign_envelope_week
    return unless returned_to == "sobres"
    p = supplier_payment
    self.envelope_week = p.envelope_week if p.paid_with == "sobres"
    self.envelope_week ||= EnvelopeWeek.for(created_at || Time.current).start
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
