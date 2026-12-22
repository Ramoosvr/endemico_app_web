# Diego (22/dic): la baguette ya no se pide. El Sandwich se vende solo con
# Bagel o Pan de masa madre.
# La opción "Baguette" del grupo "Pan" se desactiva (no se borra), así que las
# ventas y preparaciones pasadas con baguette siguen igual en los reportes.
# No toca ventas, pagos, recetas ni inventario.
class RemoveBaguetteFromSandwich < ActiveRecord::Migration[8.1]
  def up
    set_active(1, 0)
  end

  def down
    set_active(0, 1)
  end

  private

  def set_active(from, to)
    execute <<~SQL
      UPDATE option_choices SET active = #{to}, updated_at = CURRENT_TIMESTAMP
      WHERE active = #{from} AND LOWER(TRIM(name)) = 'baguette'
        AND option_group_id IN (
          SELECT g.id FROM option_groups g JOIN products p ON p.id = g.product_id
          WHERE LOWER(TRIM(g.name)) = 'pan' AND LOWER(TRIM(p.name)) = 'sandwich'
        )
    SQL
  end
end
