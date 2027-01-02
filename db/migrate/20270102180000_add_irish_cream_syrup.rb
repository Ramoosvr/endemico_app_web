# Diego (02/01): ya hay "Jarabe de crema irlandesa" en la Matriz (TES-24,
# DaVinci 1000 ml) y se ofrece en las mismas bebidas que los demás jarabes.
# Se agrega "Crema irlandesa" al final de "Pump de jarabe extra" (+$10) y de
# "Sabor" en Latte / Iced latte (+$15), al mismo precio que Avellana en cada
# grupo. Cada pump descuenta 15 ml. No toca ventas ni el stock.
# Matriz → Equivalencias POS lleva los mismos renglones para "Actualizar recetas"
# (agregarlos después del deploy: antes, la opción todavía no existe).
class AddIrishCreamSyrup < ActiveRecord::Migration[8.1]
  CODE = "TES-24".freeze
  NAME = "Crema irlandesa".freeze
  ML_PER_PUMP = 15
  GROUPS = [ "pump de jarabe extra", "sabor" ].freeze

  def up
    ing_id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(CODE)} AND archived_at IS NULL")
    return say("No existe #{CODE} en el POS: no se agrega #{NAME}") unless ing_id

    syrup_groups.each do |group_id, price, last_position|
      # Ya corrió antes (rollback y vuelta a correr): solo se vuelve a prender.
      if (old_id = choice_id(group_id))
        execute "UPDATE option_choices SET active = 1, updated_at = CURRENT_TIMESTAMP WHERE id = #{old_id}"
        next
      end

      execute <<~SQL
        INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
        VALUES (#{group_id}, #{quote(NAME)}, #{price.to_d}, 0, #{last_position.to_i + 1}, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      execute <<~SQL
        INSERT INTO option_choice_ingredients (option_choice_id, ingredient_id, quantity_per_unit, created_at, updated_at)
        VALUES (#{choice_id(group_id)}, #{ing_id}, #{ML_PER_PUMP}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end
  end

  # No se borra: puede tener ventas.
  def down
    syrup_groups.each do |group_id, _, _|
      execute "UPDATE option_choices SET active = 0, updated_at = CURRENT_TIMESTAMP WHERE option_group_id = #{group_id} AND name = #{quote(NAME)}"
    end
  end

  private

  def choice_id(group_id)
    select_value("SELECT id FROM option_choices WHERE option_group_id = #{group_id} AND name = #{quote(NAME)}")
  end

  # Grupos de jarabes (no los "Sabor" del chai, frappé o tés): los que ofrecen
  # Avellana y Caramelo sugar free. Con el precio de Avellana y la última posición.
  def syrup_groups
    select_rows(<<~SQL)
      SELECT og.id, hazelnut.extra_price,
             (SELECT MAX(position) FROM option_choices WHERE option_group_id = og.id AND active = 1)
      FROM option_groups og
      JOIN products p ON p.id = og.product_id
      JOIN option_choices hazelnut ON hazelnut.option_group_id = og.id AND hazelnut.active = 1
                                  AND LOWER(TRIM(hazelnut.name)) = 'avellana'
      WHERE og.active = 1 AND p.active = 1
        AND LOWER(TRIM(og.name)) IN (#{GROUPS.map { |g| quote(g) }.join(", ")})
        AND EXISTS (SELECT 1 FROM option_choices oc WHERE oc.option_group_id = og.id AND oc.active = 1 AND LOWER(TRIM(oc.name)) = 'caramelo sugar free')
    SQL
  end
end
