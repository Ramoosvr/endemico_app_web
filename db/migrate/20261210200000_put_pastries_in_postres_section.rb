# Diego (10/12): los panes de Fresko (Concha, Oreja, Strudel, Chocolatín y
# Tarta, POS-213..217) se dieron de alta sin sección de Matriz. Se ponen en
# POSTRES, como en la hoja. Solo cambia la sección; no toca ventas ni stock.
class PutPastriesInPostresSection < ActiveRecord::Migration[8.1]
  CODES = %w[POS-213 POS-214 POS-215 POS-216 POS-217].freeze

  def up
    position = select_value(<<~SQL)
      SELECT MIN(section_position) FROM ingredients
      WHERE section = 'POSTRES' AND archived_at IS NULL
    SQL
    return if position.nil?

    codes = CODES.map { |c| quote(c) }.join(", ")
    execute <<~SQL
      UPDATE ingredients SET section = 'POSTRES', section_position = #{position.to_i}, updated_at = CURRENT_TIMESTAMP
      WHERE external_id IN (#{codes}) AND archived_at IS NULL AND COALESCE(section, '') <> 'POSTRES'
    SQL
  end

  def down; end
end
