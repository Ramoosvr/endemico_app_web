# Diego (14/12): segunda parte de FixVerdeMatchaArrivalInPackages. El té de
# Verde matcha (100 g de Té Frutos Rojos, TES-03) se dio de alta por error
# como insumo nuevo TES-19 "Frutos del bosque" (1 pza). La migración anterior
# no lo movió porque TES-19 también tiene el movimiento de "Stock inicial 0"
# que se crea al darlo de alta. Aquí ese movimiento en 0 no cuenta.
# Qué hace: pasa la entrada a Té Frutos Rojos como 100 g, le suma 100 g al
# stock (salvo que ya se haya contado después) y archiva "Frutos del bosque"
# (nunca se borra). Si TES-19 ya tuvo ventas u otros movimientos, no hace nada.
class MoveFrutosDelBosqueTea < ActiveRecord::Migration[8.1]
  WRONG_TEA = "TES-19".freeze
  TEA = "TES-03".freeze
  TEA_GRAMS = 100
  NOTE = "corregido 14/12".freeze

  def up
    wrong_id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(WRONG_TEA)}")
    tea = select_rows("SELECT id, unit_cost FROM ingredients WHERE external_id = #{quote(TEA)} AND archived_at IS NULL").first
    unless wrong_id && tea
      say "#{WRONG_TEA} o #{TEA} no existe; no se cambió nada"
      return
    end
    entries = select_rows(<<~SQL)
      SELECT id, created_at FROM inventory_movements
      WHERE ingredient_id = #{wrong_id} AND kind = 'compra' AND quantity = 1
        AND LOWER(TRIM(supplier)) = 'verde matcha'
        AND (note IS NULL OR note NOT LIKE #{quote("%#{NOTE}%")})
    SQL
    if entries.size != 1
      say "#{WRONG_TEA}: #{entries.size} entradas de 1 pza de Verde matcha; no se cambió nada"
      return
    end
    entry_id, created_at = entries.first
    others = select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM inventory_movements WHERE ingredient_id = #{wrong_id} AND id <> #{entry_id} AND quantity <> 0
    SQL
    if others.positive?
      say "#{WRONG_TEA} ya tiene otros movimientos; no se cambió nada"
      return
    end

    tea_id, tea_cost = tea
    execute <<~SQL
      UPDATE inventory_movements SET ingredient_id = #{tea_id}, quantity = #{TEA_GRAMS},
        unit_cost = #{tea_cost.nil? ? 'NULL' : quote(tea_cost)},
        note = SUBSTR(COALESCE(note || ' · ', '') || #{quote("#{NOTE}: era Té Frutos Rojos #{TEA_GRAMS} g (se capturó como Frutos del bosque 1 pza)")}, 1, 255),
        updated_at = CURRENT_TIMESTAMP
      WHERE id = #{entry_id}
    SQL
    execute "UPDATE ingredients SET stock = 0, archived_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP WHERE id = #{wrong_id}"

    counted = select_value(<<~SQL)
      SELECT 1 FROM inventory_movements WHERE ingredient_id = #{tea_id} AND kind = 'ajuste' AND created_at > #{quote(created_at)}
    SQL
    if counted
      say "#{TEA}: ya se contó después de la entrada; el stock no se toca"
    else
      execute "UPDATE ingredients SET stock = stock + #{TEA_GRAMS}, updated_at = CURRENT_TIMESTAMP WHERE id = #{tea_id}"
      say "#{TEA}: +#{TEA_GRAMS} g al stock"
    end
  end

  # Dato corregido de una compra real: no se regresa a como estaba mal.
  def down; end
end
