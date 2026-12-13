# Diego (12/12): al preparar (cold brew, aderezos) la pantalla Preparación
# muestra cómo se prepara. Los pasos vienen de la columna "Pasos" de la
# tarjeta de Matriz y se guardan en el insumo preparado.
class AddPreparationStepsToIngredients < ActiveRecord::Migration[8.1]
  def change
    add_column :ingredients, :preparation_steps, :text
  end
end
