# Diego (23 dic): el corte no se guarda si el conteo de stock no es igual al
# sistema. Cada intento que no cuadró queda aquí, y si de verdad falta o sobra
# una pieza, el mismo registro es la autorización que resuelve Bedelia.
# No toca cortes, ventas ni stock de antes.
class CreateStockCountAttempts < ActiveRecord::Migration[8.1]
  def change
    create_table :stock_count_attempts do |t|
      t.references :user, null: false, foreign_key: true
      t.string :kind, null: false
      t.string :shift
      t.string :status, null: false, default: "intento"
      t.json :rows, null: false, default: []
      t.text :reason
      t.string :resolved_by # nombre: Bedelia autoriza desde Slack, sin sesión del POS
      t.datetime :resolved_at
      t.timestamps
    end
    add_index :stock_count_attempts, [ :status, :created_at ]
  end
end
