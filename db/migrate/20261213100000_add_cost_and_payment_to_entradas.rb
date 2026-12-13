# Bot Paco (Diego 13/12): cada "Llegó mercancía" guarda cuánto costó y a qué
# proveedor, y se liga al pago a proveedor que la cubre. Solo agrega columnas
# (vacías en las entradas viejas): no toca stock, ventas ni pagos. También
# guarda cómo se concilió un precio distinto al de Matriz.
class AddCostAndPaymentToEntradas < ActiveRecord::Migration[8.1]
  def change
    # Un ticket de "Llegó mercancía": proveedor, quién y la foto (obligatoria).
    create_table :arrival_tickets do |t|
      t.references :user, null: false, foreign_key: true
      t.string :supplier, null: false
      t.string :note
      t.boolean :invoice, null: false, default: false # con factura / sin factura
      t.decimal :extra_cost, precision: 10, scale: 2, null: false, default: 0 # envío, bolsas…
      t.string :extra_note
      t.references :supplier_payment, foreign_key: false
      t.datetime :annulled_at
      t.timestamps
    end
    add_reference :inventory_movements, :arrival_ticket, foreign_key: false, index: true
    add_column :inventory_movements, :cost, :decimal, precision: 10, scale: 2
    add_column :inventory_movements, :supplier, :string
    add_reference :inventory_movements, :supplier_payment, foreign_key: false, index: true
    # Conciliación de precio contra Matriz: "una_vez" o "actualizar_matriz".
    add_column :inventory_movements, :price_review, :string
    add_column :inventory_movements, :price_reviewed_at, :datetime
    add_column :inventory_movements, :price_reviewed_by_id, :integer
  end
end
