# Un ticket de "Llegó mercancía": todo lo que llegó junto de un proveedor, con
# la foto del ticket (obligatoria). Cada insumo es un InventoryMovement "compra".
class ArrivalTicket < ApplicationRecord
  MAX_PHOTO = SupplierPayment::MAX_PHOTO

  belongs_to :user
  belongs_to :supplier_payment, optional: true
  has_one_attached :photo
  has_many :entradas, class_name: "InventoryMovement", dependent: :nullify

  validates :supplier, presence: true, length: { maximum: 80 }
  validates :extra_cost, numericality: { greater_than_or_equal_to: 0, less_than: 100_000 }
  validates :extra_note, length: { maximum: 80 }

  scope :live, -> { where(annulled_at: nil) }

  def invoice_label = invoice? ? "Con factura" : "Sin factura"
  validate :photo_required

  private

  def photo_required
    if !photo.attached?
      errors.add(:base, "Tómale foto al ticket")
    elsif !photo.blob.content_type.to_s.start_with?("image/")
      errors.add(:base, "La foto del ticket debe ser una imagen")
    elsif photo.blob.byte_size > MAX_PHOTO
      errors.add(:base, "La foto pesa más de 15 MB")
    end
  end
end
