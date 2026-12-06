# Lo que lleva 1 gramo de un aderezo preparado (Pesto, Chipotle), según su
# tarjeta en el Recetario de Matriz (cantidad ÷ rendimiento).
class PreparationLine < ApplicationRecord
  belongs_to :output_ingredient, class_name: "Ingredient"
  belongs_to :ingredient

  validates :quantity_per_gram, numericality: { greater_than: 0 }

  scope :ordered, -> { order(:position, :id) }
end
