# Baristas que piden cortesías: cada pedido de barista guarda quién es y
# qué productos salieron gratis (2 al día). Solo agrega tablas y columnas;
# no cambia ventas pasadas.
class CreateBaristasAndStaffCourtesies < ActiveRecord::Migration[8.1]
  NAMES = %w[Bedelia Ivette Jorge Carlos Perla].freeze

  def up
    create_table :baristas do |t|
      t.string  :name, null: false
      t.boolean :active, null: false, default: true
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :baristas, :name, unique: true

    add_reference :orders, :barista, foreign_key: { to_table: :baristas }, null: true
    add_column :order_items, :staff_courtesy, :boolean, null: false, default: false

    now = Time.current
    NAMES.each_with_index do |name, i|
      execute ActiveRecord::Base.sanitize_sql_array(
        [ "INSERT INTO baristas (name, active, position, created_at, updated_at) VALUES (?, ?, ?, ?, ?)", name, true, i, now, now ]
      )
    end
  end

  def down
    remove_column :order_items, :staff_courtesy
    remove_reference :orders, :barista, foreign_key: { to_table: :baristas }
    drop_table :baristas
  end
end
