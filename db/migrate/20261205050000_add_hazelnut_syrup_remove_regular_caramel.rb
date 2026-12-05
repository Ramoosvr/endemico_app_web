# Diego (04/12): en Endémico solo hay jarabe de caramelo Sugar Free y llega
# jarabe de Avellana.
#   - "Avellana" se agrega después de "Coco" en "Pump de jarabe extra"
#     (+$10, 22 bebidas) y en "Sabor" de Latte / Iced latte (+$15), con el
#     mismo precio que Coco en cada grupo. Cada pump descuenta 15 ml de
#     "Jarabe Avellana" (TES-11, insumo nuevo; no existía en la Matriz).
#   - "Caramelo" normal se apaga en esos grupos; queda "Caramelo sugar free".
#     No se borra nada: las ventas pasadas con "Caramelo" siguen en reportes.
# Matriz → Inventario y Equivalencias POS dicen lo mismo para "Actualizar recetas".
class AddHazelnutSyrupRemoveRegularCaramel < ActiveRecord::Migration[8.1]
  CODE = "TES-11".freeze
  NAME = "Avellana".freeze
  INGREDIENT = "Jarabe Avellana".freeze
  ML_PER_PUMP = 15
  STOCK = 900
  GROUPS = [ "pump de jarabe extra", "sabor" ].freeze

  def up
    ing_id = ingredient_id
    syrup_groups.each do |group_id|
      choices = select_rows("SELECT id, LOWER(TRIM(name)), position, extra_price FROM option_choices WHERE option_group_id = #{group_id} AND active = 1")
      by_name = choices.to_h { |id, name, pos, price| [ name, { id: id, pos: pos.to_i, price: price } ] }

      if (caramel = by_name["caramelo"]) && by_name["caramelo sugar free"]
        execute "UPDATE option_choices SET active = 0, updated_at = CURRENT_TIMESTAMP WHERE id = #{caramel[:id]}"
      end
      next if by_name[NAME.downcase]

      # Si ya existe apagada (rollback previo), solo se vuelve a prender.
      if (old_id = select_value("SELECT id FROM option_choices WHERE option_group_id = #{group_id} AND name = #{quote(NAME)}"))
        execute "UPDATE option_choices SET active = 1, updated_at = CURRENT_TIMESTAMP WHERE id = #{old_id}"
        next
      end

      coco = by_name["coco"]
      position = coco[:pos] + 1
      execute "UPDATE option_choices SET position = position + 1, updated_at = CURRENT_TIMESTAMP WHERE option_group_id = #{group_id} AND position >= #{position}"
      execute <<~SQL
        INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
        VALUES (#{group_id}, #{quote(NAME)}, #{coco[:price].to_d}, 0, #{position}, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      choice_id = select_value("SELECT MAX(id) FROM option_choices WHERE option_group_id = #{group_id} AND name = #{quote(NAME)}")
      execute <<~SQL
        INSERT INTO option_choice_ingredients (option_choice_id, ingredient_id, quantity_per_unit, created_at, updated_at)
        VALUES (#{choice_id}, #{ing_id}, #{ML_PER_PUMP}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end
  end

  def down
    syrup_groups(active_only: false).each do |group_id|
      execute "UPDATE option_choices SET active = 0, updated_at = CURRENT_TIMESTAMP WHERE option_group_id = #{group_id} AND name = #{quote(NAME)}"
      execute "UPDATE option_choices SET active = 1, updated_at = CURRENT_TIMESTAMP WHERE option_group_id = #{group_id} AND LOWER(TRIM(name)) = 'caramelo'"
    end
  end

  private

  # Grupos de jarabes: los que ofrecen Coco y Caramelo sugar free.
  def syrup_groups(active_only: true)
    active = active_only ? "AND oc.active = 1" : ""
    select_values(<<~SQL)
      SELECT og.id FROM option_groups og
      JOIN products p ON p.id = og.product_id
      WHERE og.active = 1 AND p.active = 1
        AND LOWER(TRIM(og.name)) IN (#{GROUPS.map { |g| quote(g) }.join(", ")})
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id #{active} AND LOWER(TRIM(oc.name)) = 'coco')
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id #{active} AND LOWER(TRIM(oc.name)) = 'caramelo sugar free')
    SQL
  end

  # Jarabe Avellana DaVinci 1000 ml, $275 (como los otros DaVinci).
  # Diego (04/12): hay 900 ml. Se carga como "carga_inicial" para que la
  # Matriz no lo vuelva a pisar en su primera sincronización.
  def ingredient_id
    existing = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(CODE)} OR LOWER(name) = #{quote(INGREDIENT.downcase)}")
    return existing if existing

    section_position = select_value("SELECT section_position FROM ingredients WHERE external_id = 'TES-08'") || 0
    position = select_value("SELECT position FROM ingredients WHERE external_id = 'TES-09'").to_i
    execute <<~SQL
      INSERT INTO ingredients (name, unit, stock, min_stock, cost_per_unit, unit_cost, external_id, category, section, section_position, position,
                               brand, package_size, package_unit, package_count, package_price, initial_stock, created_at, updated_at)
      VALUES (#{quote(INGREDIENT)}, 'ml', #{STOCK}, 0, 0.28, 0.275, #{quote(CODE)}, 'otros', 'TÉS', #{section_position}, #{position},
              'DaVinci', 1000, 'ml', 1, 275, #{STOCK}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(CODE)}")
    execute <<~SQL
      INSERT INTO inventory_movements (ingredient_id, kind, quantity, stock_after, unit_cost, note, created_at, updated_at)
      VALUES (#{id}, 'carga_inicial', #{STOCK}, #{STOCK}, 0.275, 'Stock inicial: #{STOCK} ml (Diego 04/12)', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    id
  end
end
