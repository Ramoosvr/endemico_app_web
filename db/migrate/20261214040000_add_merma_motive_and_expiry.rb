# Merma con motivo (para separar la merma por motivo en el reporte) y fecha de
# caducidad en lo que llega (Llegó mercancía). Solo agrega columnas: no borra
# ni cambia datos, salvo llenar el motivo de las mermas que ya existían.
class AddMermaMotiveAndExpiry < ActiveRecord::Migration[8.1]
  class MigrationMerma < ApplicationRecord
    self.table_name = "mermas"
  end

  def up
    add_column :mermas, :motive, :string
    add_index :mermas, :motive

    add_column :inventory_movements, :expires_on, :date
    add_column :inventory_movements, :expiry_handled_at, :datetime
    add_column :inventory_movements, :expiry_handled_by_id, :integer
    add_column :inventory_movements, :expiry_outcome, :string
    add_index :inventory_movements, :expires_on

    # nil = según la sección (desechables, complementos, equipo y hielo no caducan).
    add_column :ingredients, :tracks_expiry, :boolean

    MigrationMerma.reset_column_information
    MigrationMerma.find_each do |m|
      m.update_columns(motive: Merma.infer_motive(m.reason))
    end
  end

  def down
    remove_column :ingredients, :tracks_expiry
    remove_index :inventory_movements, :expires_on
    remove_column :inventory_movements, :expiry_outcome
    remove_column :inventory_movements, :expiry_handled_by_id
    remove_column :inventory_movements, :expiry_handled_at
    remove_column :inventory_movements, :expires_on
    remove_index :mermas, :motive
    remove_column :mermas, :motive
  end
end
