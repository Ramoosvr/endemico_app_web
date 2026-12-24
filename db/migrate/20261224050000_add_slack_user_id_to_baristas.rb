# Usuario de Slack de cada barista, para que Remy etiquete a quienes están en turno
# cuando algo preparado llega a su mínimo. Se edita en Ajustes > Baristas.
class AddSlackUserIdToBaristas < ActiveRecord::Migration[8.1]
  # Miembros de #preparacion al 2026-12-23. Jorge = Jorge Mendo ("Jorgito").
  INITIAL = { "bedelia" => "U0CPY7M7C3W", "ivette" => "U0CPNBC0ZUK", "perla" => "U0CPP9XV50D",
              "carlos" => "U0CSVP7JLCQ", "jorge" => "U0CQ998LVC6" }.freeze

  class MigrationBarista < ActiveRecord::Base
    self.table_name = "baristas"
  end

  def up
    add_column :baristas, :slack_user_id, :string
    MigrationBarista.reset_column_information
    MigrationBarista.find_each do |b|
      id = INITIAL[b.name.to_s.split.first.to_s.downcase]
      b.update_columns(slack_user_id: id) if id
    end
  end

  def down
    remove_column :baristas, :slack_user_id
  end
end
