# Día(s) de descanso de cada barista, para que Vision y Asistencia no los marquen como faltas.
# Se guardan como números de día de la semana separados por coma (0 = domingo ... 6 = sábado).
class AddRestDaysToBaristas < ActiveRecord::Migration[8.1]
  # Descansos que dio Diego el 2026-12-18.
  INITIAL = { "perla" => "0", "ivette" => "0", "carlos" => "5", "jorge" => "6", "bedelia" => "4" }.freeze

  class MigrationBarista < ActiveRecord::Base
    self.table_name = "baristas"
  end

  def up
    add_column :baristas, :rest_days, :string, null: false, default: ""
    MigrationBarista.reset_column_information
    MigrationBarista.find_each do |b|
      days = INITIAL[b.name.to_s.split.first.to_s.downcase]
      b.update_columns(rest_days: days) if days
    end
  end

  def down
    remove_column :baristas, :rest_days
  end
end
