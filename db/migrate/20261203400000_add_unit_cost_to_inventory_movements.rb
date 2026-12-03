# Cada movimiento guarda el costo unitario del insumo (precio de Matriz) en el
# momento en que pasó. Así Ganancias usa el costo del día de la venta, y si
# mañana sube la leche las ventas viejas no cambian. Los movimientos viejos
# quedan en NULL y se calculan con el costo actual (no se toca ningún dato).
class AddUnitCostToInventoryMovements < ActiveRecord::Migration[8.1]
  def change
    add_column :inventory_movements, :unit_cost, :decimal, precision: 16, scale: 6
  end
end
