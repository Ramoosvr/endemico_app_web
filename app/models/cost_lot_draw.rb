# Lo que una salida (venta, merma, conteo…) sacó de un lote, y a qué precio.
class CostLotDraw < ApplicationRecord
  belongs_to :cost_lot
  belongs_to :inventory_movement
end
