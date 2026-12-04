# Costo por tamaño: el "Costo Total" de la tarjeta de cada tamaño en Matriz
# (Latte 12 oz $21.21, 16 oz $22.60). Es lo que paga un barista por ese
# tamaño; vacío, paga el costo del producto.
class AddFixedCostToOptionChoices < ActiveRecord::Migration[8.1]
  def change
    add_column :option_choices, :fixed_cost, :decimal, precision: 10, scale: 2
  end
end
