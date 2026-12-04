# Producción por lote (sandwiches): al producir se descuentan los insumos y
# sube el stock del producto; al vender solo baja el stock del producto.
# El Sandwich queda marcado así si hay exactamente un producto activo con
# ese nombre.
class CreateProductions < ActiveRecord::Migration[8.1]
  def up
    add_column :products, :batch_production, :boolean, default: false, null: false

    create_table :productions do |t|
      t.references :product, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.integer :quantity, null: false
      t.datetime :annulled_at
      t.integer :annulled_by_user_id
      t.timestamps
    end
    add_index :productions, :created_at

    ids = select_values("SELECT id FROM products WHERE active = 1 AND LOWER(TRIM(name)) = 'sandwich'")
    if ids.size == 1
      execute "UPDATE products SET batch_production = 1 WHERE id = #{ids.first.to_i}"
      say "Sandwich (##{ids.first}) se produce por lote"
    else
      say "Sandwich: #{ids.size} productos coinciden; márcalo a mano en Productos"
    end
  end

  def down
    drop_table :productions
    remove_column :products, :batch_production
  end
end
