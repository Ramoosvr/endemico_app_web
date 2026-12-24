# Una cosa que llevó una bebida de prueba. Sin insumo = no estaba en el stock.
class DrinkTestLine < ApplicationRecord
  belongs_to :drink_test, inverse_of: :lines
  belongs_to :ingredient, optional: true

  validates :name, presence: true, length: { maximum: 80, message: "El nombre de una cosa es muy largo" }

  # "8 oz de Leche entera", "2 shots de Café en grano"
  def label = "#{DrinkUnits.quantity(entered_amount, entered_unit)} de #{name}"
end
