# Preparación (Diego 2026-12-06):
# - Aderezos (Pesto, Chipotle): el barista pone el sobrante del lote anterior
#   (va a merma) y los gramos que salieron; se descuentan los insumos de la
#   receta de Matriz y el stock del aderezo queda en esos gramos.
# - Sándwiches: se elige el pan y cuántos; se descuenta la receta sin el
#   aderezo. Al venderse solo se descuenta el aderezo elegido.
# - Los sándwiches preparados que no se venden van a merma (prepared_wastes).
# - El contador viejo de sándwiches (955) queda en 0.
class CreatePreparations < ActiveRecord::Migration[8.1]
  def up
    # Receta por gramo de cada aderezo, viene de la tarjeta de Matriz.
    create_table :preparation_lines do |t|
      t.integer :output_ingredient_id, null: false
      t.integer :ingredient_id, null: false
      t.decimal :quantity_per_gram, precision: 14, scale: 6, null: false
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :preparation_lines, :output_ingredient_id
    add_foreign_key :preparation_lines, :ingredients, column: :output_ingredient_id
    add_foreign_key :preparation_lines, :ingredients

    change_column_null :productions, :product_id, true
    change_column_null :productions, :quantity, true
    add_column :productions, :kind, :string, null: false, default: "sandwich"
    add_column :productions, :output_ingredient_id, :integer
    add_column :productions, :grams, :decimal, precision: 12, scale: 3
    add_column :productions, :leftover_grams, :decimal, precision: 12, scale: 3
    add_column :productions, :bread_choice_id, :integer

    create_table :prepared_wastes do |t|
      t.references :product, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.integer :quantity, null: false
      t.decimal :value, precision: 12, scale: 2
      t.text :reason
      t.timestamps
    end
    add_index :prepared_wastes, :created_at

    execute "UPDATE products SET stock = 0 WHERE batch_production = 1"
    seed_recipes
  end

  # Recetas de Matriz al 2026-12-06 (tarjetas Pesto y Chipotle) para que la
  # pantalla sirva desde el deploy; "Actualizar recetas" las reemplaza.
  # Cebolla se deja fuera: en Inventario se cuenta por pieza y la tarjeta
  # dice gramos.
  RECIPES = {
    "ADE-01" => [ 435, { "ALI-20" => 200, "ALI-21" => 50, "ALI-27" => 25, "ALI-28" => 10,
                         "ALI-04" => 50, "ALI-32" => 2, "ALI-29" => 2, "ALI-31" => 5 } ],
    "ADE-02" => [ 437, { "ALI-15" => 32, "ALI-22" => 150, "ALI-29" => 10, "ALI-30" => 10, "ALI-24" => 220 } ]
  }.freeze

  def seed_recipes
    RECIPES.each do |output_code, (yield_grams, lines)|
      output_id = select_value("SELECT id FROM ingredients WHERE external_id = #{connection.quote(output_code)} AND archived_at IS NULL")
      next say("#{output_code} no existe, sin receta") unless output_id
      lines.each_with_index do |(code, qty), i|
        ing_id = select_value("SELECT id FROM ingredients WHERE external_id = #{connection.quote(code)} AND archived_at IS NULL")
        next say("#{code} no existe, se omite") unless ing_id
        per_gram = (qty.to_d / yield_grams).round(6)
        execute <<~SQL
          INSERT INTO preparation_lines (output_ingredient_id, ingredient_id, quantity_per_gram, position, created_at, updated_at)
          VALUES (#{output_id.to_i}, #{ing_id.to_i}, #{per_gram}, #{i}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
        SQL
      end
    end
  end

  def down
    drop_table :prepared_wastes
    remove_column :productions, :bread_choice_id
    remove_column :productions, :leftover_grams
    remove_column :productions, :grams
    remove_column :productions, :output_ingredient_id
    remove_column :productions, :kind
    drop_table :preparation_lines
  end
end
