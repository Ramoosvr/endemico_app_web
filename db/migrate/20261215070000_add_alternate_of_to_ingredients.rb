# Diego (14 dic): "misma cosa, otra marca". Un insumo puede ser marca alterna
# de otro (Yogurt oikos → Yogurt Griego Kirkland). Las recetas siguen
# apuntando al principal; al vender se descuenta primero de la alterna.
class AddAlternateOfToIngredients < ActiveRecord::Migration[8.1]
  def change
    add_reference :ingredients, :alternate_of, foreign_key: { to_table: :ingredients }, null: true
  end
end
