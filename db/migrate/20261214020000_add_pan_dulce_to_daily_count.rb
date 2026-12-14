# Diego (13 dic): el pan dulce también va en el conteo diario de Almacén
# (no se cuenta en el corte de caja). Se cuenta en piezas.
class AddPanDulceToDailyCount < ActiveRecord::Migration[8.1]
  CODES = %w[POS-213 POS-214 POS-215 POS-216 POS-217].freeze # Concha, Oreja, Strudel, Chocolatín, Tarta

  def up
    ing = Class.new(ActiveRecord::Base) { self.table_name = "ingredients" }
    last = ing.maximum(:daily_count_position).to_i
    CODES.each_with_index do |code, i|
      ing.where(external_id: code).update_all(daily_count: true, daily_count_position: last + i + 1, count_mode: "piezas")
    end
  end

  def down
    Class.new(ActiveRecord::Base) { self.table_name = "ingredients" }
      .where(external_id: CODES).update_all(daily_count: false, daily_count_position: 0)
  end
end
