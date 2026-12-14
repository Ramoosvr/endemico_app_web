# Diego (14/12): la mercancía de Verde matcha del 14/12 (2:46 pm) se capturó
# mal en "Llegó mercancía" y Roz avisó faltantes que no eran.
# Según la foto del ticket:
#   - 8 paquetes de 50 Vaso 16 oz curvo (DES-07)  → se capturaron 8 pza
#   - 4 paquetes de 100 Tapa boquilla (DES-09)     → se capturaron 4 pza
#   - 4 paquetes de 50 Vaso 8 oz (DES-02)          → se capturaron 4 pza
#   - 4 paquetes de 50 Vaso 4 oz (DES-01)          → se capturaron 4 pza
#   - 100 g de té "Frutos del bosque" = Té Frutos Rojos (TES-03); la barista
#     lo dio de alta como insumo nuevo TES-19 "Frutos del bosque" (1 pza).
# Qué hace:
#   - Corrige la cantidad de cada entrada (mismo costo, mismo ticket y pago) y
#     suma al stock la diferencia. Si después de la entrada ya hubo un conteo
#     (ajuste), no suma al stock: el conteo ya lo dejó bien.
#   - Pasa la entrada del té a Té Frutos Rojos como 100 g y archiva
#     "Frutos del bosque" (nunca se borra). En Matriz se quita la fila TES-19.
# No toca ventas, pagos ni otras entradas. Si no encuentra la entrada tal cual
# se capturó (ya corregida o anulada), no hace nada con ella.
class FixVerdeMatchaArrivalInPackages < ActiveRecord::Migration[8.1]
  DAY = "2026-12-14".freeze
  SUPPLIER = "verde matcha".freeze
  PACKAGES = [
    # cod, capturado, piezas por paquete
    [ "DES-07", 8, 50 ],
    [ "DES-09", 4, 100 ],
    [ "DES-02", 4, 50 ],
    [ "DES-01", 4, 50 ]
  ].freeze
  WRONG_TEA = "TES-19".freeze
  TEA = "TES-03".freeze
  TEA_GRAMS = 100
  NOTE = "corregido 14/12".freeze

  def up
    PACKAGES.each do |cod, captured, per_package|
      entry = entry_for(cod, captured)
      next unless entry
      entry_id, ing_id, created_at = entry
      real = captured * per_package
      delta = real - captured
      append_note(entry_id, "#{NOTE}: #{captured} paq. de #{per_package} = #{real} pza (se capturó #{captured} pza)")
      execute "UPDATE inventory_movements SET quantity = #{real}, updated_at = CURRENT_TIMESTAMP WHERE id = #{entry_id}"
      add_stock(ing_id, delta, created_at, cod)
    end
    move_tea
  end

  # Datos corregidos de una compra real: no se regresan a como estaban mal.
  def down; end

  private

  # [id, ingredient_id, created_at] de la entrada tal cual se capturó, o nil.
  def entry_for(cod, captured)
    ing_id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(cod)}")
    unless ing_id
      say "#{cod}: no existe; no se cambió nada"
      return nil
    end
    rows = select_rows(<<~SQL)
      SELECT id, ingredient_id, created_at FROM inventory_movements
      WHERE ingredient_id = #{ing_id} AND kind = 'compra' AND quantity = #{captured}
        AND LOWER(TRIM(supplier)) = #{quote(SUPPLIER)} AND DATE(created_at, '-7 hours') = #{quote(DAY)}
        AND (note IS NULL OR note NOT LIKE #{quote("%#{NOTE}%")})
    SQL
    if rows.size != 1
      say "#{cod}: #{rows.size} entradas de #{captured} de Verde matcha el #{DAY}; no se cambió nada"
      return nil
    end
    annulled = select_value("SELECT 1 FROM inventory_movements WHERE kind = 'compra' AND note LIKE #{quote("%##{rows[0][0]}")}")
    if annulled
      say "#{cod}: la entrada ##{rows[0][0]} ya se anuló; no se cambió nada"
      return nil
    end
    rows.first
  end

  def append_note(entry_id, text)
    execute <<~SQL
      UPDATE inventory_movements SET note = SUBSTR(COALESCE(note || ' · ', '') || #{quote(text)}, 1, 255)
      WHERE id = #{entry_id}
    SQL
  end

  def add_stock(ing_id, delta, since, label)
    counted = select_value(<<~SQL)
      SELECT 1 FROM inventory_movements WHERE ingredient_id = #{ing_id} AND kind = 'ajuste' AND created_at > #{quote(since)}
    SQL
    if counted
      say "#{label}: ya se contó después de la entrada; el stock no se toca"
      return
    end
    execute "UPDATE ingredients SET stock = stock + #{delta}, updated_at = CURRENT_TIMESTAMP WHERE id = #{ing_id}"
    say "#{label}: +#{delta} al stock"
  end

  def move_tea
    wrong_id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(WRONG_TEA)}")
    tea = select_rows("SELECT id, unit_cost FROM ingredients WHERE external_id = #{quote(TEA)} AND archived_at IS NULL").first
    unless wrong_id && tea
      say "#{WRONG_TEA} o #{TEA} no existe; el té no se movió"
      return
    end
    entry = entry_for(WRONG_TEA, 1)
    return unless entry
    entry_id, _, created_at = entry
    others = select_value("SELECT COUNT(*) FROM inventory_movements WHERE ingredient_id = #{wrong_id} AND id <> #{entry_id}").to_i
    if others.positive?
      say "#{WRONG_TEA} ya tiene otros movimientos; el té no se movió"
      return
    end
    tea_id, tea_cost = tea
    append_note(entry_id, "#{NOTE}: era Té Frutos Rojos #{TEA_GRAMS} g (se capturó como Frutos del bosque 1 pza)")
    execute <<~SQL
      UPDATE inventory_movements SET ingredient_id = #{tea_id}, quantity = #{TEA_GRAMS},
        unit_cost = #{tea_cost.nil? ? 'NULL' : quote(tea_cost)}, updated_at = CURRENT_TIMESTAMP
      WHERE id = #{entry_id}
    SQL
    execute "UPDATE ingredients SET stock = 0, archived_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = #{wrong_id}"
    add_stock(tea_id, TEA_GRAMS, created_at, TEA)
  end
end
