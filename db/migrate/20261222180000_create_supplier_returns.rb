# Diego (22 dic): lo de Calido y los pies que no se vende se puede regresar.
# Cada devolución baja del stock sin contar como merma. Si al proveedor se le
# debe, se descuenta de su siguiente pago; si no, queda pendiente hasta que
# lo reponga o regrese el dinero.
class CreateSupplierReturns < ActiveRecord::Migration[8.1]
  def change
    create_table :supplier_returns do |t|
      t.string :supplier, null: false
      t.references :ingredient, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.references :inventory_movement, foreign_key: true
      # El pago donde se descontó.
      t.references :supplier_payment, foreign_key: true
      t.integer :quantity, null: false
      t.decimal :value, precision: 10, scale: 2, default: 0, null: false
      t.string :handed_to, null: false
      # "repuesto" o "dinero"; nil = pendiente (o descontado en supplier_payment).
      t.string :resolution
      t.datetime :resolved_at
      t.references :resolved_by, foreign_key: { to_table: :users }
      t.datetime :annulled_at
      t.references :annulled_by, foreign_key: { to_table: :users }
      t.timestamps
    end
  end
end
