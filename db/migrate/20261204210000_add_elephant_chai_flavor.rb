# Jorge (03/12): chais nuevos. "Vainilla" (sugar free) pasa a Chai Flamingo
# Vainilla y "Especias" a Chai Tigre: eso se liga en Matriz → Equivalencias
# POS. Chai Elephant es un sabor nuevo: aquí solo se agrega la opción
# "Elephant" al grupo Sabor de cada bebida de chai. Qué descuenta lo decide
# Matriz (fila Sabor · Elephant → Chai Elephant); se deja ligado de una vez.
class AddElephantChaiFlavor < ActiveRecord::Migration[8.1]
  NAME = "Elephant".freeze

  def up
    ing_id = select_value("SELECT id FROM ingredients WHERE external_id = 'POS-07' AND archived_at IS NULL")
    groups = select_rows(<<~SQL)
      SELECT og.id FROM option_groups og
      JOIN products p ON p.id = og.product_id
      WHERE og.active = 1 AND LOWER(og.name) = 'sabor' AND p.active = 1
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id AND LOWER(oc.name) = 'especias')
    SQL
    groups.each do |(group_id)|
      next if select_value("SELECT 1 FROM option_choices WHERE option_group_id = #{group_id} AND LOWER(name) = #{quote(NAME.downcase)}")

      position = select_value("SELECT COALESCE(MAX(position), 0) + 1 FROM option_choices WHERE option_group_id = #{group_id}").to_i
      execute <<~SQL
        INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, ingredient_id, created_at, updated_at)
        VALUES (#{group_id}, #{quote(NAME)}, 0, 0, #{position}, 1, 1, #{ing_id || "NULL"}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end
  end

  def down
    execute "UPDATE option_choices SET active = 0 WHERE name = #{quote(NAME)}"
  end
end
