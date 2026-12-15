# Diego (14 dic): costeo PEPS (primeras entradas, primeras salidas). Cada
# llegada es un lote con el precio que de verdad se pagó; cada salida (venta,
# merma, preparación, conteo) se cobra del lote más viejo. Además el precio
# de Matriz se actualiza solo con la última compra (candado de 50%).
#
# Arranque: lo que hay hoy en stock se reparte en lotes con las compras más
# recientes que lo explican (a su precio pagado y con su caducidad); lo que
# quede sin compra que lo explique entra como "Stock al arrancar" al precio
# de Matriz de hoy. No toca ventas, movimientos ni stock.
class CreateCostLots < ActiveRecord::Migration[8.1]
  class Ing < ActiveRecord::Base
    self.table_name = "ingredients"
  end

  class Mov < ActiveRecord::Base
    self.table_name = "inventory_movements"
  end

  class Lot < ActiveRecord::Base
    self.table_name = "cost_lots"
  end

  ANNUL_NOTE = "Anulación de entrada #".freeze

  def up
    create_table :cost_lots do |t|
      t.references :ingredient, null: false, foreign_key: true
      t.references :inventory_movement, foreign_key: true # la entrada que lo creó
      t.string :origin, null: false # compra, arranque, ajuste, devolucion, produccion, carga_inicial
      t.string :supplier
      t.datetime :received_at, null: false
      t.decimal :quantity, precision: 12, scale: 3, null: false
      t.decimal :remaining, precision: 12, scale: 3, null: false
      t.decimal :unit_cost, precision: 16, scale: 6, null: false, default: 0
      t.date :expires_on
      t.datetime :exhausted_at
      t.timestamps
    end
    add_index :cost_lots, [ :ingredient_id, :received_at, :id ]

    # Qué salió de cada lote (venta, merma…). Nunca se borra.
    create_table :cost_lot_draws do |t|
      t.references :cost_lot, null: false, foreign_key: true
      t.references :inventory_movement, null: false, foreign_key: true
      t.decimal :quantity, precision: 12, scale: 3, null: false
      t.decimal :unit_cost, precision: 16, scale: 6, null: false
      t.datetime :created_at, null: false
    end

    # Precio que el POS le pide a Matriz escribir (último precio pagado).
    add_column :ingredients, :pending_package_price, :decimal, precision: 10, scale: 2
    add_column :ingredients, :pending_price_at, :datetime

    seed_lots
  end

  def down
    remove_column :ingredients, :pending_price_at
    remove_column :ingredients, :pending_package_price
    drop_table :cost_lot_draws
    drop_table :cost_lots
  end

  private

  def seed_lots
    now = Time.current
    annulled = Mov.where(kind: "compra").where("note LIKE ?", "#{ANNUL_NOTE}%").pluck(:note)
                  .map { |n| n[/#(\d+)/, 1].to_i }
    Ing.where(archived_at: nil).where("stock > 0").find_each do |ing|
      left = ing.stock.to_d
      lots = []
      Mov.where(ingredient_id: ing.id, kind: "compra").where("quantity > 0").where("cost > 0")
         .where.not(id: annulled).order(created_at: :desc, id: :desc).each do |m|
        break unless left.positive?
        take = [ m.quantity.to_d, left ].min
        lots << { inventory_movement_id: m.id, origin: "compra", supplier: m.supplier, received_at: m.created_at,
                  quantity: m.quantity, remaining: take, unit_cost: (m.cost.to_d / m.quantity.to_d).round(6),
                  expires_on: m.expires_on }
        left -= take
      end
      if left.positive?
        oldest = lots.map { |l| l[:received_at] }.min
        lots << { inventory_movement_id: nil, origin: "arranque", supplier: nil,
                  received_at: oldest ? oldest - 1.second : now, quantity: left, remaining: left,
                  unit_cost: (ing.unit_cost.presence || ing.cost_per_unit).to_d, expires_on: nil }
      end
      lots.each { |l| Lot.create!(l.merge(ingredient_id: ing.id)) }
    end
  end
end
