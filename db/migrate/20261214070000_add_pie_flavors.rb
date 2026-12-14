# Diego (13/12): hay 3 pies distintos. Al vender un Pie el barista tiene que
# elegir cuál, y cada uno descuenta 1 pieza de su propio insumo de Matriz:
#   - Guayaba → POS-05 "Pie Guayaba" (fila nueva en Matriz)
#   - Queso   → POS-09 "Pie Queso"   (fila nueva en Matriz)
#   - Plátano → POS-03 "Pie" de siempre (en Matriz se renombra "Pie Plátano")
# Grupo "Sabor" obligatorio y sin preselección; los tres a $95 (sin extra).
# La línea de receta del Pie pasa a "se elige en Sabor", igual que el Pan dulce
# con "Pan". Piezas y costo de Guayaba/Queso quedan pendientes (Matriz).
# Se quita la lista vieja "Incluye: Pie" del primer POS (no descontaba).
# Las ventas pasadas no se tocan.
class AddPieFlavors < ActiveRecord::Migration[8.1]
  GROUP = "Sabor".freeze
  FLAVORS = [ [ "Guayaba", "POS-05" ], [ "Queso", "POS-09" ], [ "Plátano", "POS-03" ] ].freeze

  def up
    product_id = pie_product_id
    unless product_id
      say "No hay exactamente un producto activo \"Pie\"; no se cambió nada"
      return
    end
    if select_value("SELECT 1 FROM option_groups WHERE product_id = #{product_id} AND active = 1 AND LOWER(TRIM(name)) = 'sabor'")
      say "El Pie ya tiene grupo Sabor; no se cambió nada"
      return
    end

    execute <<~SQL
      INSERT INTO option_groups (product_id, name, required, selection_mode, position, active, preselect_first, included_choices, extra_choice_price, created_at, updated_at)
      VALUES (#{product_id}, #{quote(GROUP)}, 1, 'single', 0, 1, 0, 0, 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    group_id = select_value("SELECT MAX(id) FROM option_groups WHERE product_id = #{product_id} AND name = #{quote(GROUP)}")

    FLAVORS.each_with_index do |(name, code), i|
      ing_id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(code)} AND archived_at IS NULL")
      say "#{name}: insumo #{code} #{ing_id ? "(##{ing_id})" : "NO EXISTE, la opción queda sin insumo"}"
      execute <<~SQL
        INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, ingredient_id, created_at, updated_at)
        VALUES (#{group_id}, #{quote(name)}, 0, 0, #{i}, 1, 1, #{ing_id || "NULL"}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end

    # La pieza que descuenta la receta la decide el sabor elegido.
    execute <<~SQL
      UPDATE recipe_lines SET slot = #{quote(GROUP)}, updated_at = CURRENT_TIMESTAMP
      WHERE product_id = #{product_id} AND (slot IS NULL OR TRIM(slot) = '')
    SQL

    # Lista vieja del primer POS ("Incluye: Pie · desmarca para quitar"): ya no
    # descuenta nada (manda la receta) y en el pop-up confunde junto al sabor.
    execute "DELETE FROM product_ingredients WHERE product_id = #{product_id}"
  end

  # Apaga el grupo (no se borra: puede tener ventas) y la receta vuelve a
  # descontar siempre el insumo de la línea (POS-03).
  def down
    product_id = pie_product_id
    return unless product_id

    execute "UPDATE option_groups SET active = 0, updated_at = CURRENT_TIMESTAMP WHERE product_id = #{product_id} AND active = 1 AND name = #{quote(GROUP)}"
    execute "UPDATE recipe_lines SET slot = NULL, updated_at = CURRENT_TIMESTAMP WHERE product_id = #{product_id} AND slot = #{quote(GROUP)}"
    pie_ing = select_value("SELECT id FROM ingredients WHERE external_id = 'POS-03'")
    if pie_ing && !select_value("SELECT 1 FROM product_ingredients WHERE product_id = #{product_id}")
      execute <<~SQL
        INSERT INTO product_ingredients (product_id, ingredient_id, default_included, extra_price, position, quantity_per_unit, created_at, updated_at)
        VALUES (#{product_id}, #{pie_ing}, 1, 0, 0, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end
  end

  private

  def pie_product_id
    ids = select_values("SELECT id FROM products WHERE active = 1 AND LOWER(TRIM(name)) = 'pie'")
    ids.size == 1 ? ids.first : nil
  end
end
