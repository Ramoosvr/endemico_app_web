# Diego (16/dic): en los Smoothies se debe poder elegir la leche (POS y app).
# - Smoothie Berries y Smoothie Tropical llevan el grupo "Leche" (obligatorio,
#   Entera ya marcada), con las mismas leches que el Latte: Almendra, Coco,
#   Avena y Soya +$10 (Diego lo eligió así), Entera y Deslactosada light sin costo.
# - Los 90 ml de "Leche (3 oz)" de la receta (Matriz) pasan a ser la leche
#   elegida: la línea de leche entera queda con slot "Leche". En Equivalencias
#   POS, la fila "Leche (3 oz)" lleva "Leche" en SE ELIGE EN para que
#   "Actualizar recetas" lo deje igual.
# Solo agrega filas y marca el slot; no toca ventas, pagos ni inventario.
class AddMilkChoiceToSmoothies < ActiveRecord::Migration[8.1]
  SMOOTHIES = [ "Smoothie Berries", "Smoothie Tropical" ].freeze

  MILKS = [
    [ "Entera", 0, "LEC-01" ], [ "Deslactosada light", 0, "LEC-02" ], [ "Almendra", 10, "LEC-04" ],
    [ "Coco", 10, "ALI-37" ], [ "Avena", 10, "LEC-03" ], [ "Soya", 10, "LEC-05" ]
  ].freeze

  def up
    whole_milk = ingredient_id("LEC-01")

    SMOOTHIES.each do |name|
      pid = select_value("SELECT id FROM products WHERE LOWER(TRIM(name)) = #{quote(name.downcase)}")
      next unless pid

      unless select_value("SELECT 1 FROM option_groups WHERE product_id = #{pid} AND LOWER(name) = 'leche'")
        gid = insert(<<~SQL)
          INSERT INTO option_groups (product_id, name, required, selection_mode, position, preselect_first, active, created_at, updated_at)
          VALUES (#{pid}, 'Leche', 1, 'single', 20, 1, 1, #{now}, #{now})
        SQL
        MILKS.each_with_index do |(cname, extra, cod), i|
          iid = ingredient_id(cod)
          execute <<~SQL
            INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, ingredient_id, active, available, created_at, updated_at)
            VALUES (#{gid}, #{quote(cname)}, #{extra}, #{i.zero? ? 1 : 0}, #{i}, #{iid || 'NULL'}, 1, 1, #{now}, #{now})
          SQL
        end
      end

      next unless whole_milk

      execute <<~SQL
        UPDATE recipe_lines SET slot = 'Leche', updated_at = #{now}
        WHERE product_id = #{pid} AND ingredient_id = #{whole_milk} AND slot IS NULL
      SQL
    end
  end

  def down
    SMOOTHIES.each do |name|
      pid = select_value("SELECT id FROM products WHERE LOWER(TRIM(name)) = #{quote(name.downcase)}")
      next unless pid

      execute "UPDATE recipe_lines SET slot = NULL WHERE product_id = #{pid} AND slot = 'Leche'"
      gids = select_values("SELECT id FROM option_groups WHERE product_id = #{pid} AND name = 'Leche'")
      next if gids.empty?

      choice_ids = select_values("SELECT id FROM option_choices WHERE option_group_id IN (#{gids.join(',')})")
      # Si ya hay ventas con una leche elegida, solo se oculta el grupo; nunca se borra una venta.
      used = choice_ids.any? && select_value(
        "SELECT 1 FROM order_item_option_choices WHERE option_choice_id IN (#{choice_ids.join(',')})"
      )
      if used
        execute "UPDATE option_groups SET active = 0 WHERE id IN (#{gids.join(',')})"
      else
        execute "DELETE FROM option_choice_ingredients WHERE option_choice_id IN (#{choice_ids.join(',')})" if choice_ids.any?
        execute "DELETE FROM option_choices WHERE option_group_id IN (#{gids.join(',')})"
        execute "DELETE FROM option_groups WHERE id IN (#{gids.join(',')})"
      end
    end
  end

  private

  def ingredient_id(cod)
    select_value("SELECT id FROM ingredients WHERE external_id = #{quote(cod)} AND archived_at IS NULL")
  end

  def now
    "CURRENT_TIMESTAMP"
  end
end
