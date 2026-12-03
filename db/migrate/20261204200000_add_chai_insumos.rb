# Jorge (03/12): tres chais nuevos en insumos, con 1 bolsa de cada uno y
# su precio por bolsa (el costo por gramo sale de ahí).
# Van en POLVOS, SALSAS Y MEZCLADORES (junto a Chai Especias). Como son
# "POS-", la siguiente sincronización los agrega solos a la Matriz.
class AddChaiInsumos < ActiveRecord::Migration[8.1]
  SECTION = "POLVOS, SALSAS Y MEZCLADORES".freeze
  CHAIS = [
    [ "POS-06", "Chai Flamingo Vainilla", 1520, 1227 ],
    [ "POS-07", "Chai Elephant", 1814, 956 ],
    [ "POS-08", "Chai Tigre", 1814, 956 ]
  ].freeze

  def up
    section_position = select_value("SELECT section_position FROM ingredients WHERE section = #{quote(SECTION)} LIMIT 1").to_i
    CHAIS.each do |code, name, grams, price|
      per_gram = (price.to_d / grams).round(6)
      next if select_value("SELECT 1 FROM ingredients WHERE external_id = #{quote(code)} OR " \
                           "(LOWER(TRIM(name)) = #{quote(name.downcase)} AND archived_at IS NULL)")

      position = select_value("SELECT COALESCE(MAX(position), 0) + 1 FROM ingredients").to_i
      execute <<~SQL
        INSERT INTO ingredients (name, unit, stock, initial_stock, min_stock, cost_per_unit, unit_cost, external_id,
                                 category, section, section_position, position,
                                 package_size, package_unit, package_count, package_price, created_at, updated_at)
        VALUES (#{quote(name)}, 'g', #{grams}, #{grams}, 0, #{per_gram.round(2)}, #{per_gram}, #{quote(code)},
                'otros', #{quote(SECTION)}, #{section_position}, #{position},
                #{grams}, 'g', 1, #{price}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(code)}")
      execute <<~SQL
        INSERT INTO inventory_movements (ingredient_id, kind, quantity, stock_after, note, created_at, updated_at)
        VALUES (#{id}, 'ajuste', #{grams}, #{grams}, #{quote("Alta del insumo #{name}: 1 bolsa de #{grams} g")}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end
  end

  def down
    CHAIS.each do |code, *|
      id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(code)}")
      next unless id
      if select_value("SELECT 1 FROM inventory_movements WHERE ingredient_id = #{id} AND kind <> 'ajuste'")
        execute "UPDATE ingredients SET archived_at = CURRENT_TIMESTAMP WHERE id = #{id}"
      else
        execute "DELETE FROM inventory_movements WHERE ingredient_id = #{id}"
        execute "DELETE FROM ingredients WHERE id = #{id}"
      end
    end
  end
end
