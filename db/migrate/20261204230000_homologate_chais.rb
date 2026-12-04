# Diego (03/12): solo quedan 3 chais.
#   - Chai Flamingo Vainilla SF (POS-06): vainilla sugar free.
#   - Chai Elephant Vainilla (POS-07): vainilla normal.
#   - Chai Tigre Especias (POS-08): chai especias, caliente y frío.
# Los chais viejos (POL-03 Especias, POL-04 Vainilla SF, POL-05 Especias SF)
# pasan su stock al nuevo que les toca; al quitarlos de la Matriz quedan
# archivados con su historial (nunca se borran).
#
# Sabor en las 4 bebidas de chai (calientes y frías):
#   "Vainilla sugar free" (Flamingo), "Vainilla" (Elephant) y "Especias" (Tigre).
#   El sabor "Elephant" (agregado el 03/12) se desactiva.
# Las opciones quedan ligadas aquí para que se descuente bien desde el deploy;
# Matriz → Equivalencias POS dice lo mismo para "Actualizar recetas".
class HomologateChais < ActiveRecord::Migration[8.1]
  FLAMINGO = "POS-06".freeze
  ELEPHANT = "POS-07".freeze
  TIGRE    = "POS-08".freeze
  NAMES = { FLAMINGO => "Chai Flamingo Vainilla SF", ELEPHANT => "Chai Elephant Vainilla", TIGRE => "Chai Tigre Especias" }.freeze
  # viejo => nuevo
  MERGES = { "POL-03" => TIGRE, "POL-04" => FLAMINGO, "POL-05" => TIGRE }.freeze
  SF = "Vainilla sugar free".freeze

  def up
    ids = NAMES.keys.to_h { |code| [ code, ingredient_id(code) ] }
    return say("Faltan los chais nuevos (POS-06/07/08), no se cambia nada.") if ids.values.any?(&:nil?)

    # Nombres iguales a la Matriz (la sincronización los mantiene desde ahí).
    NAMES.each { |code, name| execute "UPDATE ingredients SET name = #{quote(name)}, updated_at = CURRENT_TIMESTAMP WHERE id = #{ids[code]}" }

    MERGES.each do |old_code, new_code|
      old = select_one("SELECT id, name, stock, unit_cost FROM ingredients WHERE external_id = #{quote(old_code)}")
      next unless old

      # Recetas que usaban el chai viejo usan el nuevo.
      execute "UPDATE recipe_lines SET ingredient_id = #{ids[new_code]}, updated_at = CURRENT_TIMESTAMP WHERE ingredient_id = #{old["id"]}"

      qty = old["stock"].to_d
      next if qty.zero?
      move(old["id"], -qty, old["unit_cost"], "Homologación de chais: pasa a #{NAMES[new_code]}")
      new_cost = select_value("SELECT unit_cost FROM ingredients WHERE id = #{ids[new_code]}")
      move(ids[new_code], qty, new_cost, "Homologación de chais: viene de #{old["name"]} (#{old_code})")
    end

    # Las 4 bebidas de chai (calientes y frías) quedan con los mismos 3 sabores.
    chai_sabor_groups.each do |group_id, _product_name|
      by_name = select_rows("SELECT id, LOWER(TRIM(name)) FROM option_choices WHERE option_group_id = #{group_id} AND active = 1")
                  .to_h { |id, name| [ name, id ] }

      # El sabor "Elephant" ya no se ofrece: el Elephant es la "Vainilla".
      execute "UPDATE option_choices SET active = 0, updated_at = CURRENT_TIMESTAMP WHERE id = #{by_name["elephant"]}" if by_name["elephant"]

      sf_id = by_name[SF.downcase] || insert_choice(group_id, before: by_name["vainilla"] || by_name["especias"])
      link(sf_id, ids[FLAMINGO])
      link(by_name["vainilla"], ids[ELEPHANT])
      link(by_name["especias"], ids[TIGRE])
    end
  end

  # El stock movido no se regresa (quedan los movimientos en el historial);
  # solo se regresan los nombres de las opciones.
  def down
    chai_sabor_groups.each do |group_id, _|
      execute "UPDATE option_choices SET active = 0 WHERE option_group_id = #{group_id} AND LOWER(name) = #{quote(SF.downcase)}"
      execute "UPDATE option_choices SET active = 1 WHERE option_group_id = #{group_id} AND LOWER(name) = 'elephant'"
    end
  end

  private

  def ingredient_id(code)
    select_value("SELECT id FROM ingredients WHERE external_id = #{quote(code)}")
  end

  # Grupos "Sabor" activos de bebidas de chai (los que tienen "Especias").
  def chai_sabor_groups
    select_rows(<<~SQL)
      SELECT og.id, p.name FROM option_groups og
      JOIN products p ON p.id = og.product_id
      WHERE og.active = 1 AND LOWER(og.name) = 'sabor'
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id
                    AND oc.active = 1 AND LOWER(oc.name) = 'especias')
    SQL
  end

  def link(choice_id, ing_id)
    return unless choice_id
    execute "UPDATE option_choices SET ingredient_id = #{ing_id}, updated_at = CURRENT_TIMESTAMP WHERE id = #{choice_id}"
  end

  def insert_choice(group_id, before:)
    position = before ? select_value("SELECT position FROM option_choices WHERE id = #{before}").to_i : 0
    execute "UPDATE option_choices SET position = position + 1 WHERE option_group_id = #{group_id} AND position >= #{position}"
    execute <<~SQL
      INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
      VALUES (#{group_id}, #{quote(SF)}, 0, 0, #{position}, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    select_value("SELECT id FROM option_choices WHERE option_group_id = #{group_id} AND name = #{quote(SF)} ORDER BY id DESC LIMIT 1")
  end

  # Mueve stock y deja el movimiento en el historial.
  def move(ing_id, delta, unit_cost, note)
    execute "UPDATE ingredients SET stock = stock + #{delta}, updated_at = CURRENT_TIMESTAMP WHERE id = #{ing_id}"
    stock_after = select_value("SELECT stock FROM ingredients WHERE id = #{ing_id}")
    execute <<~SQL
      INSERT INTO inventory_movements (ingredient_id, kind, quantity, stock_after, unit_cost, note, created_at, updated_at)
      VALUES (#{ing_id}, 'ajuste', #{delta}, #{stock_after}, #{unit_cost.nil? ? "NULL" : unit_cost}, #{quote(note)}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
  end
end
