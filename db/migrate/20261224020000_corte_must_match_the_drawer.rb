# Diego (23 dic): el corte tiene que cuadrar con lo que el sistema sabe que hay
# en la caja desde el corte anterior, y al sacar dinero de los sobres se anota
# de qué sobre (el código del corte) salió.
# Solo agrega columnas y tablas: no cambia cortes, ventas ni pagos de antes.
class CorteMustMatchTheDrawer < ActiveRecord::Migration[8.1]
  def change
    change_table :cash_counts, bulk: true do |t|
      # Lo que debía haber al guardar (nil en los cortes de antes de esta regla).
      t.decimal :cash_expected, precision: 10, scale: 2
      t.decimal :usd_expected, precision: 10, scale: 2
      t.decimal :card_expected, precision: 10, scale: 2
      t.decimal :cash_sales, precision: 10, scale: 2
      t.decimal :usd_sobre, precision: 10, scale: 2
      t.json :cash_lines # cómo se llegó a lo que debía haber
      t.datetime :counted_from
      t.datetime :annulled_at
      t.integer :annulled_by_user_id
      t.string :annul_reason
    end

    create_table :money_count_attempts do |t|
      t.references :user, null: false, foreign_key: true
      t.references :cash_count, foreign_key: true # el corte que se guardó con esta autorización
      t.string :kind, null: false
      t.string :shift
      t.string :status, null: false, default: "intento"
      t.json :rows, null: false, default: []
      t.text :reason
      t.string :resolved_by
      t.datetime :resolved_at
      t.timestamps
    end
    add_index :money_count_attempts, [ :status, :created_at ]

    create_table :envelope_draws do |t|
      t.references :cash_count, null: false, foreign_key: true # el sobre
      t.references :drawable, polymorphic: true, null: false   # pago, retiro, entrada a caja o devolución
      t.decimal :amount, precision: 10, scale: 2, null: false  # negativo: regresó al sobre
      t.datetime :released_at # se anuló o ya no se pagó con sobres
      t.timestamps
    end
  end
end
