# Pasos para preparar un insumo preparado (Pesto, Cold Brew), tal como están
# en la columna "Pasos" de su tarjeta en el Recetario de Matriz. Se ven en la
# pantalla Preparación.
class AddPreparationStepsToIngredients < ActiveRecord::Migration[8.1]
  def change
    add_column :ingredients, :preparation_steps, :text
  end
end
