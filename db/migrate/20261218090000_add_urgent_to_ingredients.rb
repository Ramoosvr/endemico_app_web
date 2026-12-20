# Insumos urgentes (Diego, 18 dic 2026): se marcan en la Matriz (columna
# URGENTE) y ROZ los trata con prisa: arriba de la lista, aviso inmediato y
# recordatorio más pronto.
class AddUrgentToIngredients < ActiveRecord::Migration[8.1]
  def change
    add_column :ingredients, :urgent, :boolean, default: false, null: false
  end
end
