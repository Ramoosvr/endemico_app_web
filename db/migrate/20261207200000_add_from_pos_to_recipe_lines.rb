# Recipes made in the POS ("Venderlo en Main" on an insumo) are not in the
# Matriz Recetario, so "Actualizar recetas" must not remove them.
# Also gives Agua mineral back its recipe (1 pza of the Agua Mineral insumo),
# which a recetario update removed.
class AddFromPosToRecipeLines < ActiveRecord::Migration[8.1]
  def up
    add_column :recipe_lines, :from_pos, :boolean, default: false, null: false

    product = select_one("SELECT id FROM products WHERE active = 1 AND LOWER(TRIM(name)) = 'agua mineral' ORDER BY id DESC LIMIT 1")
    return say("Agua mineral: no hay producto") unless product

    pid = product["id"]
    if select_value("SELECT COUNT(*) FROM recipe_lines WHERE product_id = #{pid}").to_i.positive?
      return say("Agua mineral ya tiene receta")
    end

    ing = select_value("SELECT id FROM ingredients WHERE archived_at IS NULL AND (external_id = 'EMB-02' OR LOWER(TRIM(name)) = 'agua mineral') ORDER BY (external_id = 'EMB-02') DESC, id LIMIT 1")
    return say("Agua mineral: no hay insumo") unless ing

    now = connection.quote(Time.current)
    execute <<~SQL
      INSERT INTO recipe_lines (product_id, ingredient_id, quantity, position, from_pos, created_at, updated_at)
      VALUES (#{pid}, #{ing}, 1, 0, 1, #{now}, #{now})
    SQL
    say "Agua mineral (##{pid}): receta 1 pza del insumo ##{ing}"
  end

  def down
    remove_column :recipe_lines, :from_pos
  end
end
