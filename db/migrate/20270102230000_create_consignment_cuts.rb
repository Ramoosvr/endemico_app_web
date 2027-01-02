# Corte de un proveedor a consigna (Calido): cada viernes se paga solo lo
# vendido. `lines` guarda la cuenta de cada producto y de qué entregas salió;
# `consignment_settled_qty` es lo que ya se pagó o se regresó de cada entrega.
class CreateConsignmentCuts < ActiveRecord::Migration[8.0]
  def change
    create_table :consignment_cuts do |t|
      t.string :supplier, null: false
      t.references :user, null: false, foreign_key: true
      t.references :supplier_payment, null: false, foreign_key: true, index: { unique: true }
      t.decimal :total, precision: 10, scale: 2, null: false
      t.json :lines, null: false
      t.timestamps
    end
    add_column :inventory_movements, :consignment_settled_qty, :decimal, precision: 12, scale: 3, default: 0, null: false
  end
end
