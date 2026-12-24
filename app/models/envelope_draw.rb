# Dinero que salió de un sobre (el de un cierre, por su código): un pago a
# proveedor, un retiro o efectivo que se pasó a la caja. Con cantidad negativa
# es dinero que regresó al sobre (devolución de un proveedor).
class EnvelopeDraw < ApplicationRecord
  belongs_to :cash_count
  belongs_to :drawable, polymorphic: true

  scope :live, -> { where(released_at: nil) }

  def live? = released_at.nil?
  def code = cash_count.code || "corte ##{cash_count_id}"
end
