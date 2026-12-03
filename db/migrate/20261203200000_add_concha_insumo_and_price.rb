# Jorge (02/12): la Concha se vende en $60 (antes $45) y tiene su insumo en
# Stock → Postres, como los demás postres (POS-01…04). Arranca con 9 piezas.
# La receta (Concha → 1 pza de Concha) va en Matriz → Recetas POS; si se
# hace solo en el POS, la siguiente sincronización la borra.
class AddConchaInsumoAndPrice < ActiveRecord::Migration[8.1]
  NAME  = "Concha".freeze
  CODE  = "POS-05".freeze
  COST  = 30
  PRICE = 60
  STOCK = 9

  def up
    execute "UPDATE products SET price = #{PRICE}, updated_at = CURRENT_TIMESTAMP WHERE name = #{quote(NAME)}"

    return if select_value("SELECT 1 FROM ingredients WHERE external_id = #{quote(CODE)} OR " \
                           "(LOWER(TRIM(name)) = #{quote(NAME.downcase)} AND archived_at IS NULL)")

    position = select_value("SELECT COALESCE(MAX(position), 0) + 1 FROM ingredients").to_i
    section_position = select_value("SELECT section_position FROM ingredients WHERE section = 'POSTRES' LIMIT 1").to_i
    execute <<~SQL
      INSERT INTO ingredients (name, unit, stock, initial_stock, min_stock, cost_per_unit, unit_cost,
                               external_id, category, section, section_position, position,
                               package_size, package_unit, package_count, package_price, created_at, updated_at)
      VALUES (#{quote(NAME)}, 'pza', #{STOCK}, #{STOCK}, 0, #{COST}, #{COST},
              #{quote(CODE)}, 'comida', 'POSTRES', #{section_position}, #{position},
              1, 'pza', 1, #{COST}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(CODE)}")
    execute <<~SQL
      INSERT INTO inventory_movements (ingredient_id, kind, quantity, stock_after, note, created_at, updated_at)
      VALUES (#{id}, 'ajuste', #{STOCK}, #{STOCK}, 'Alta del insumo Concha con 9 piezas', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
  end

  def down
    execute "UPDATE products SET price = 45 WHERE name = #{quote(NAME)}"
    id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(CODE)}")
    return unless id
    if select_value("SELECT 1 FROM inventory_movements WHERE ingredient_id = #{id} AND kind <> 'ajuste'")
      execute "UPDATE ingredients SET archived_at = CURRENT_TIMESTAMP WHERE id = #{id}"
    else
      execute "DELETE FROM inventory_movements WHERE ingredient_id = #{id}"
      execute "DELETE FROM ingredients WHERE id = #{id}"
    end
  end
end
