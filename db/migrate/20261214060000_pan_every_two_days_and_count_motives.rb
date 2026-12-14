# Diego (13 dic, noche):
# - El pan dulce se renueva cada 2 días (antes 3).
# - Conteo completo del domingo 13: la burrata y la lechuga se caducaron
#   (las marcaron "No sé"), y lo que faltó de leche deslactosada fue un error
#   del conteo del 6 dic, no leche tirada. Solo cambia el motivo; el stock y
#   las cantidades no se tocan.
class PanEveryTwoDaysAndCountMotives < ActiveRecord::Migration[8.1]
  PAN = %w[POS-213 POS-214 POS-215 POS-216 POS-217].freeze
  EXPIRED = %w[ALI-05 ALI-17].freeze # burrata, lechuga
  MILK = "LEC-02".freeze
  MILK_NOTE = "error del conteo del 6 dic".freeze

  def up
    codes = PAN.map { |c| connection.quote(c) }.join(", ")
    execute "UPDATE ingredients SET renew_every_days = 2 WHERE external_id IN (#{codes}) AND renew_every_days = 3"

    count = select_one("SELECT id FROM stock_counts WHERE day = '2026-12-13' AND kind = 'completo' AND status = 'cerrado'")
    return unless count

    lines = select_all(<<~SQL).to_a
      SELECT l.id, l.merma_id, i.external_id FROM stock_count_lines l
      JOIN ingredients i ON i.id = l.ingredient_id
      WHERE l.stock_count_id = #{count['id'].to_i} AND l.merma_id IS NOT NULL
        AND i.external_id IN (#{(EXPIRED + [ MILK ]).map { |c| connection.quote(c) }.join(', ')})
    SQL

    lines.each do |l|
      if l["external_id"] == MILK
        reason = "Conteo de almacén (completo 13/12): Otro: #{MILK_NOTE}"
        execute "UPDATE mermas SET motive = 'Otro', reason = #{connection.quote(reason)} WHERE id = #{l['merma_id'].to_i}"
      else
        reason = "Conteo de almacén (completo 13/12): Caducó o se echó a perder"
        execute "UPDATE mermas SET motive = 'Caducado', reason = #{connection.quote(reason)} WHERE id = #{l['merma_id'].to_i}"
        execute "UPDATE stock_count_lines SET reason = 'Caducó o se echó a perder' WHERE id = #{l['id'].to_i}"
      end
    end
  end

  def down
    codes = PAN.map { |c| connection.quote(c) }.join(", ")
    execute "UPDATE ingredients SET renew_every_days = 3 WHERE external_id IN (#{codes}) AND renew_every_days = 2"
  end
end
