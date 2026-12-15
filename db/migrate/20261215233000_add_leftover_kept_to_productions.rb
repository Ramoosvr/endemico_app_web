# Preparación de aderezos: el barista elige si lo que sobró del lote anterior
# se queda (se suma al stock) o se va a merma. Las preparaciones viejas
# quedan en false (antes todo sobrante iba a merma).
class AddLeftoverKeptToProductions < ActiveRecord::Migration[8.1]
  def change
    add_column :productions, :leftover_kept, :boolean, default: false, null: false
  end
end
