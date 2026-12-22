# Diego (22 dic): "que la merma real sea lo que realmente se ha tirado". Lo que
# faltó al contar (leche servida de más, mango, vasos) deja de sumar ahí y queda
# aparte. También corrige panes que se contaron como tirados y no lo fueron.
# No cambia ninguna merma, valor ni stock: solo en qué grupo se cuenta.
class MermaRealOnlyThrownAway < ActiveRecord::Migration[8.1]
  # Salieron de un conteo: nadie los tiró en ese momento (ids de live).
  FROM_COUNTS = [ 27, 28, 38, 41, 48, 58, 71, 73, 74 ].freeze
  # Diego (13 dic): error del conteo del 6 dic, no leche tirada.
  MILK_COUNT_ERROR = 33
  # Conteo del 21 dic: faltaron 4 chocolatines y sobraron 3 orejas; se confundieron.
  MIXED_UP_BREAD = 123
  # [código, día, piezas, pesos, por qué]
  CORRECTIONS = [
    [ "POS-213", "2026-12-19", -2, -61.00, "2 conchas no se tiraron: se vendieron el 20/12" ],
    [ "Dona blanca", "2026-12-17", -1, -20.00, "1 dona no se tiró: se regaló el 15/12 (pedido #1009)" ]
  ].freeze

  def up
    add_column :merma_corrections, :verdict, :string, null: false, default: "real"
    add_column :merma_corrections, :amount, :decimal, precision: 12, scale: 3

    # Solo en la base que tiene esas mermas.
    return unless select_value("SELECT 1 FROM merma_corrections WHERE note = '3 chocolatines que sí se perdieron'")

    execute "UPDATE merma_corrections SET verdict = 'sin_explicar' WHERE ingredient_id IN (SELECT id FROM ingredients WHERE external_id = 'LEC-02')"
    execute "UPDATE merma_corrections SET verdict = 'registro' WHERE note = '3 chocolatines que sí se perdieron'"
    # verdict_by vacío: si un admin ya eligió otra cosa, se respeta.
    execute "UPDATE mermas SET verdict = 'sin_explicar' WHERE id IN (#{FROM_COUNTS.join(',')}) AND verdict_by_id IS NULL"
    execute "UPDATE mermas SET verdict = 'registro' WHERE id IN (#{MILK_COUNT_ERROR}, #{MIXED_UP_BREAD}) AND verdict_by_id IS NULL"

    CORRECTIONS.each do |key, day, amount, value, note|
      id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(key)} OR name = #{quote(key)} ORDER BY id LIMIT 1")
      next unless id
      execute <<~SQL.squish
        INSERT INTO merma_corrections (ingredient_id, day, amount, value, note, verdict, created_at, updated_at)
        VALUES (#{id.to_i}, #{quote(day)}, #{amount}, #{value}, #{quote(note)}, 'real', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end
  end

  def down
    CORRECTIONS.each { |c| execute "DELETE FROM merma_corrections WHERE note = #{quote(c.last)}" }
    execute "UPDATE mermas SET verdict = 'real' WHERE id IN (#{[ *FROM_COUNTS, MILK_COUNT_ERROR ].join(',')}) AND verdict_by_id IS NULL"
    execute "UPDATE mermas SET verdict = NULL WHERE id = #{MIXED_UP_BREAD} AND verdict_by_id IS NULL"
    remove_column :merma_corrections, :amount
    remove_column :merma_corrections, :verdict
  end
end
