# Rol "gerente": entra al backoffice pero solo a las secciones que el admin
# le prenda en Usuarios. Se guarda la lista de secciones permitidas.
class AddSectionsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :sections, :json, null: false, default: []
  end
end
