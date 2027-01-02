# Nueva tarea en Cerrar mañana y Cerrar tarde: rellenar el refri de mostrador.
# Va después de la tarea de guardar productos; si esa tarea ya se renombró, va al final.
# Solo agrega filas a process_tasks; no toca ventas, inventario ni días pasados.
class AddRefillFridgeToClosingChecklists < ActiveRecord::Migration[8.1]
  TITLE = "Rellenar el refri de mostrador: Ciao, Coca-Cola, Coca-Cola Light, Topo Chico y agua natural.".freeze
  AFTER = {
    "cerrar_manana" => "Revisar y almacenar productos refrigerados.",
    "cerrar_tarde"  => "Almacenar correctamente leche, alimentos y postres."
  }.freeze

  class Task < ActiveRecord::Base
    self.table_name = "process_tasks"
  end

  def up
    Task.reset_column_information
    AFTER.each do |checklist, after_title|
      tasks = Task.where(checklist: checklist)
      next if tasks.exists?(title: TITLE)

      position = tasks.find_by(title: after_title)&.position || tasks.maximum(:position) || -1
      tasks.where("position > ?", position).update_all("position = position + 1")
      tasks.create!(title: TITLE, position: position + 1, active: true)
    end
  end

  # Se quitan (no se borran) por si ya hay días marcados con ellas.
  def down
    Task.where(checklist: AFTER.keys, title: TITLE).update_all(active: false)
  end
end
