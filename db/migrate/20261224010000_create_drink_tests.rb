# Diego (23 dic): en Pruebas y cortesías, "Nueva bebida": la barista anota todo lo
# que le puso a una bebida que no está en el menú y se descuenta del stock.
# Solo agrega tablas y una columna; no toca ventas ni movimientos anteriores.
class CreateDrinkTests < ActiveRecord::Migration[8.1]
  def change
    create_table :drink_tests do |t|
      t.string :name, null: false
      t.string :note
      t.references :user, null: false, foreign_key: true
      # Lo que costó: lo del stock a su precio de lote más lo de fuera.
      t.decimal :cost, precision: 10, scale: 2, default: 0, null: false
      t.datetime :annulled_at
      t.references :annulled_by, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :drink_tests, :created_at

    create_table :drink_test_lines do |t|
      t.references :drink_test, null: false, foreign_key: true
      # nil = algo que no está en el stock: queda anotado, no descuenta.
      t.references :ingredient, foreign_key: true
      t.string :name, null: false
      # Como lo escribió la barista: 8 oz, 2 shots.
      t.decimal :entered_amount, precision: 12, scale: 3, null: false
      t.string :entered_unit, null: false
      # Lo que salió del stock, en la unidad del insumo.
      t.decimal :amount, precision: 12, scale: 3
      t.decimal :cost, precision: 10, scale: 2, default: 0, null: false
      t.timestamps
    end

    # Sin llave foránea: así SQLite solo agrega la columna y no reconstruye la tabla.
    add_reference :inventory_movements, :drink_test
  end
end
