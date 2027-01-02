# Dinero que salió de un sobre (el de un cierre, por su código): un pago a
# proveedor, un retiro o efectivo que se pasó a la caja. Con cantidad negativa
# es dinero que regresó al sobre (devolución de un proveedor). Los dólares van
# aparte en `usd_amount` (con `amount` en 0): nunca se suman a los pesos.
class EnvelopeDraw < ApplicationRecord
  belongs_to :cash_count
  belongs_to :drawable, polymorphic: true

  scope :live, -> { where(released_at: nil) }

  def live? = released_at.nil?
  # "$619.00" o "US$50.00"
  def label = usd_amount.to_d.nonzero? ? "US$#{format('%.2f', usd_amount)}" : "$#{format('%.2f', amount)}"
  def code = cash_count.code || "corte ##{cash_count_id}"
end
