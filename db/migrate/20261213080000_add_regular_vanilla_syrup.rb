# Diego (12/12): llegó a la Matriz el "Jarabe Vainilla" normal (JAR-01,
# DaVinci 1000 ml, $275, stock 0). Son tres jarabes distintos:
#   - "Vainilla francesa"   → Jarabe Vainilla Francesa (TES-04)
#   - "Vainilla"            → Jarabe Vainilla (JAR-01, nuevo)
#   - "Vainilla sugar free" → Jarabe Vainilla Sugar Free (TES-05)
# En "Pump de jarabe extra" (+$10) y en "Sabor" de Latte / Iced latte (+$15):
#   - la opción "Vainilla" de hoy (descuenta la francesa) se renombra a
#     "Vainilla francesa" y sigue descontando lo mismo;
#   - se agrega "Vainilla" nueva justo después, mismo precio, 15 ml de JAR-01.
# Las ventas pasadas guardan el nombre de la opción en order_item_option_choices,
# así que siguen diciendo "Vainilla" en reportes. No se borra nada.
# Matriz → Equivalencias POS se actualiza igual para "Actualizar recetas".
class AddRegularVanillaSyrup < ActiveRecord::Migration[8.1]
  CODE = "JAR-01".freeze
  INGREDIENT = "Jarabe Vainilla".freeze
  OLD_NAME = "Vainilla".freeze
  RENAMED = "Vainilla francesa".freeze
  ML_PER_PUMP = 15
  GROUPS = [ "pump de jarabe extra", "sabor" ].freeze

  def up
    ing_id = ingredient_id
    syrup_groups.each do |group_id|
      # Ya corrió antes (rollback y vuelta a correr): no duplicar.
      next if select_value("SELECT 1 FROM option_choices WHERE option_group_id = #{group_id} AND active = 1 AND LOWER(TRIM(name)) = #{quote(RENAMED.downcase)}")

      old = select_rows("SELECT id, position, extra_price FROM option_choices WHERE option_group_id = #{group_id} AND active = 1 AND LOWER(TRIM(name)) = #{quote(OLD_NAME.downcase)}").first
      next unless old

      old_id, pos, price = old
      execute "UPDATE option_choices SET name = #{quote(RENAMED)}, updated_at = CURRENT_TIMESTAMP WHERE id = #{old_id}"
      execute <<~SQL
        INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
        VALUES (#{group_id}, #{quote(OLD_NAME)}, #{price.to_d}, 0, #{pos.to_i}, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      choice_id = select_value("SELECT MAX(id) FROM option_choices WHERE option_group_id = #{group_id} AND name = #{quote(OLD_NAME)}")
      execute <<~SQL
        INSERT INTO option_choice_ingredients (option_choice_id, ingredient_id, quantity_per_unit, created_at, updated_at)
        VALUES (#{choice_id}, #{ing_id}, #{ML_PER_PUMP}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      reorder(group_id, choice_id, old_id)
    end
  end

  # Apaga la "Vainilla" nueva (no se borra: puede tener ventas) y regresa el
  # nombre "Vainilla" a la que descuenta la francesa.
  def down
    syrup_groups(name: RENAMED).each do |group_id|
      execute <<~SQL
        UPDATE option_choices SET active = 0, name = #{quote("#{OLD_NAME} (normal)")}, updated_at = CURRENT_TIMESTAMP
        WHERE option_group_id = #{group_id} AND active = 1 AND LOWER(TRIM(name)) = #{quote(OLD_NAME.downcase)}
      SQL
      execute <<~SQL
        UPDATE option_choices SET name = #{quote(OLD_NAME)}, updated_at = CURRENT_TIMESTAMP
        WHERE option_group_id = #{group_id} AND active = 1 AND LOWER(TRIM(name)) = #{quote(RENAMED.downcase)}
      SQL
    end
  end

  private

  # Orden que pidió Diego: Vainilla, Vainilla sugar free, Vainilla francesa,
  # y luego el resto como estaba (Caramelo sugar free, Banana, Coco, Avellana).
  def reorder(group_id, new_id, french_id)
    ids = select_rows("SELECT id, LOWER(TRIM(name)) FROM option_choices WHERE option_group_id = #{group_id} AND active = 1 ORDER BY position, id")
    sugar_free = ids.find { |_, n| n == "vainilla sugar free" }&.first
    rest = ids.map(&:first) - [ new_id, french_id, sugar_free ].compact
    ordered = [ new_id, sugar_free, french_id ].compact + rest
    ordered.each_with_index do |id, i|
      execute "UPDATE option_choices SET position = #{i}, updated_at = CURRENT_TIMESTAMP WHERE id = #{id}"
    end
  end

  # Grupos de jarabes (no los "Sabor" del chai ni del frappé): los que ofrecen
  # Coco, Caramelo sugar free y la vainilla indicada.
  def syrup_groups(name: OLD_NAME)
    select_values(<<~SQL)
      SELECT og.id FROM option_groups og
      JOIN products p ON p.id = og.product_id
      WHERE og.active = 1 AND p.active = 1
        AND LOWER(TRIM(og.name)) IN (#{GROUPS.map { |g| quote(g) }.join(", ")})
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id AND oc.active = 1 AND LOWER(TRIM(oc.name)) = 'coco')
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id AND oc.active = 1 AND LOWER(TRIM(oc.name)) = 'caramelo sugar free')
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id AND oc.active = 1 AND LOWER(TRIM(oc.name)) = #{quote(name.downcase)})
    SQL
  end

  # En live ya existe: la Matriz lo dio de alta (JAR-01, stock 0). Si no está
  # (copia local vieja), se crea igual que la Matriz, con stock 0.
  def ingredient_id
    existing = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(CODE)} AND archived_at IS NULL") ||
               select_value("SELECT id FROM ingredients WHERE LOWER(TRIM(name)) = #{quote(INGREDIENT.downcase)} AND archived_at IS NULL")
    return existing if existing

    section_position = select_value("SELECT section_position FROM ingredients WHERE external_id = 'TES-04'") || 0
    position = select_value("SELECT position FROM ingredients WHERE external_id = 'TES-04'").to_i + 1
    section = select_value("SELECT section FROM ingredients WHERE external_id = 'TES-04'") || "JARABES"
    execute <<~SQL
      INSERT INTO ingredients (name, unit, stock, min_stock, cost_per_unit, unit_cost, external_id, category, section, section_position, position,
                               brand, package_size, package_unit, package_count, package_price, supplier, initial_stock, created_at, updated_at)
      VALUES (#{quote(INGREDIENT)}, 'ml', 0, 0, 0.28, 0.275, #{quote(CODE)}, 'otros', #{quote(section)}, #{section_position}, #{position},
              'DaVinci', 1000, 'ml', 1, 275, 'Baja Coffee', 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    select_value("SELECT id FROM ingredients WHERE external_id = #{quote(CODE)}")
  end
end
