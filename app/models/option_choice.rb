class OptionChoice < ApplicationRecord
  belongs_to :option_group
  # The ingredient this choice stands for in a recipe slot
  # (Leche: Avena -> "Leche de avena"; Sabor: Especias -> "Chai Especias").
  belongs_to :ingredient, optional: true

  has_many :option_choice_ingredients, dependent: :destroy, inverse_of: :option_choice
  has_many :ingredients, through: :option_choice_ingredients

  validates :name, presence: true
  validates :extra_price, numericality: { greater_than_or_equal_to: 0 }

  scope :ordered, -> { order(:position, :id) }

  # Choice name for an insumo picked into a group. In an Aderezo group the
  # word in front goes ("Aderezo de ajo" -> "Ajo"); otherwise the insumo name
  # stays ("Pan de caja" in "Pan" stays "Pan de caja").
  def self.name_from_insumo(insumo_name, group_name)
    name = insumo_name.to_s.strip.squeeze(" ")
    group = group_name.to_s.strip.match?(/\Aaderezo/i) ? "aderezos?" : "(?!)"
    short = name.sub(/\A#{group}\s+(de\s+|del\s+)?/i, "")
    short = name if short.blank?
    short = short.downcase if short == short.upcase
    short[0].upcase + short[1..]
  end

  # What a size costs us minus the product's cost; 0 without a size cost.
  def self.staff_size_delta(product, choice)
    return 0.to_d if choice.fixed_cost.nil?
    choice.fixed_cost.to_d - product.cost.to_d
  end
end
