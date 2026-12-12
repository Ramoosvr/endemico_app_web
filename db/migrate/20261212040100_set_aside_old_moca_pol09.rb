# Diego (11/12): en Matriz el código POL-09 ya no es el polvo "Moca" sino
# "Salsa Chocolate Blanco" (otro producto). Para que las ventas pasadas no
# cambien, "Moca" se archiva con TODO su historial y suelta el código
# (queda POL-09-ANT-<id>). Se crea el nuevo POL-09 con stock 0: la hoja solo
# tiene el stock viejo de Moca, el real se cuenta en Stock del POS.
# La sincronización de Matriz le pone después marca, unidad, precio, etc.
# No toca ventas, órdenes ni movimientos.
class SetAsideOldMocaPol09 < ActiveRecord::Migration[8.1]
  def up
    old = select_one("SELECT id, name FROM ingredients WHERE external_id = 'POL-09'")
    return if old.nil? || old["name"].to_s.strip.casecmp?("Salsa Chocolate Blanco")

    old_id = old["id"].to_i
    execute <<~SQL
      UPDATE ingredients
      SET external_id = 'POL-09-ANT-#{old_id}', archived_at = COALESCE(archived_at, CURRENT_TIMESTAMP),
          updated_at = CURRENT_TIMESTAMP
      WHERE id = #{old_id}
    SQL

    # Un insumo viejo archivado ya se llamaba así (sin código): suelta el nombre.
    execute <<~SQL
      UPDATE ingredients SET name = name || ' (archivado ' || id || ')'
      WHERE LOWER(name) = 'salsa chocolate blanco' AND archived_at IS NOT NULL
    SQL

    section, section_position = select_rows(<<~SQL).first
      SELECT section, section_position FROM ingredients WHERE id = #{old_id}
    SQL
    execute <<~SQL
      INSERT INTO ingredients (name, external_id, unit, stock, initial_stock, min_stock, cost_per_unit, category,
                               section, section_position, position, brand, package_size, package_unit,
                               package_count, package_price, unit_cost, supplier, created_in_pos, created_at, updated_at)
      VALUES ('Salsa Chocolate Blanco', 'POL-09', 'ml', 0, 0, 0, 0.23, 'otros',
              #{quote(section)}, #{section_position.to_i}, 0, 'Davinci', 1890, 'ml',
              1, 434, #{434.0 / 1890}, 'Baja Coffee', 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    new_id = select_value("SELECT id FROM ingredients WHERE external_id = 'POL-09'").to_i
    execute <<~SQL
      INSERT INTO inventory_movements (ingredient_id, kind, quantity, stock_after, note, created_at, updated_at)
      VALUES (#{new_id}, 'carga_inicial', 0, 0,
              'Insumo nuevo de Matriz (antes POL-09 era Moca). Stock por contar en el POS.',
              CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
  end

  def down; end
end
