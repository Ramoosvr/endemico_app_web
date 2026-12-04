# "Pago a proveedores": what a barista paid a supplier, with an optional
# photo of the ticket. It does not touch stock. Cash can come from two places:
# "sobres" (the week's envelopes, see EnvelopeWeek) or "efectivo" (the drawer,
# subtracted from the shift's cierre).
class SupplierPayment < ApplicationRecord
  MAX_PHOTO = 15.megabytes
  PAID_WITH = {
    "sobres" => "Dinero semanal (sobres)",
    "efectivo" => "Efectivo de caja (ventas de hoy)",
    "transferencia" => "Transferencia",
    "tarjeta" => "Tarjeta"
  }.freeze

  belongs_to :user
  has_one_attached :photo

  validate :required_fields
  validate :photo_is_image

  before_create :assign_envelope_week

  scope :recent, -> { order(created_at: :desc) }

  def paid_with_label
    PAID_WITH[paid_with] || "—"
  end

  # Suppliers already used, most recent first, to suggest while typing.
  def self.known_suppliers
    where.not(supplier: [ nil, "" ]).group(:supplier).order(Arel.sql("MAX(created_at) DESC")).limit(50).pluck(:supplier)
  end

  def from_envelopes?
    paid_with == "sobres"
  end

  private

  # This week's envelopes if they cover the payment; otherwise last week's
  # (e.g. a Monday morning, before any cierre of the new week).
  def assign_envelope_week
    return unless from_envelopes?
    week = EnvelopeWeek.for(created_at || Time.current)
    self.envelope_week = week.available >= amount.to_d ? week.start : week.previous.start
  end

  def required_fields
    if supplier.blank?
      errors.add(:base, "Escribe a qué proveedor se le pagó")
    elsif supplier.length > 80
      errors.add(:base, "El nombre del proveedor es muy largo")
    end
    errors.add(:base, "Elige con qué se pagó") unless PAID_WITH.key?(paid_with)
    if description.blank?
      errors.add(:base, "Escribe qué se pagó")
    elsif description.length > 200
      errors.add(:base, "La descripción es muy larga (máximo 200 letras)")
    end
    if amount.nil? || amount <= 0
      errors.add(:base, "Escribe la cantidad pagada")
    elsif amount > 100_000
      errors.add(:base, "La cantidad es demasiado alta")
    end
  end

  def photo_is_image
    return unless photo.attached?
    errors.add(:base, "La foto debe ser una imagen") unless photo.blob.content_type.to_s.start_with?("image/")
    errors.add(:base, "La foto pesa más de 15 MB") if photo.blob.byte_size > MAX_PHOTO
  end
end
