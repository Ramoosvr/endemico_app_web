# "Pago a proveedores": what a barista paid a supplier, with an optional
# photo of the ticket. Only a record; it does not touch stock or cortes.
class SupplierPayment < ApplicationRecord
  MAX_PHOTO = 15.megabytes

  belongs_to :user
  has_one_attached :photo

  validate :description_and_amount
  validate :photo_is_image

  scope :recent, -> { order(created_at: :desc) }

  private

  def description_and_amount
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
