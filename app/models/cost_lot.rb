# Un lote PEPS de un insumo: lo que llegó junto, al precio que se pagó.
# Las salidas se cobran del lote más viejo con algo (ver Inventory::Lots).
class CostLot < ApplicationRecord
  belongs_to :ingredient
  belongs_to :inventory_movement, optional: true
  has_many :draws, class_name: "CostLotDraw", dependent: :restrict_with_error

  ORIGINS = {
    "compra" => "Llegó mercancía", "arranque" => "Stock al arrancar PEPS", "ajuste" => "Conteo (sobró)",
    "devolucion" => "Devolución", "produccion" => "Preparación", "carga_inicial" => "Carga inicial",
    "venta" => "Venta", "merma" => "Merma", "prueba" => "Prueba anulada",
    "devolucion_proveedor" => "Repuesto por el proveedor"
  }.freeze

  scope :open, -> { where("remaining > 0") }
  scope :fifo, -> { order(:received_at, :id) }

  def origin_label = ORIGINS.fetch(origin, origin.to_s.humanize)
  def value_left = (remaining.to_d * unit_cost.to_d).round(2)

  # "En uso" = el más viejo con algo; "En espera" = los demás con algo.
  def status(in_use_id)
    return "Agotado" unless remaining.to_d.positive?
    id == in_use_id ? "En uso" : "En espera"
  end
end
