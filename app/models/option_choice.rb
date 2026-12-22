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

  # Diego (12/12): cuando se acaba un insumo, la opción que lo usa se ve como
  # "agotado" y no se puede elegir, igual que si la desmarcaran a mano
  # (Leche: Coco sin leche de coco, Vainilla sin jarabe de vainilla).
  # "available" ya junta las dos cosas; la casilla "hay" del Backoffice sigue
  # siendo solo la de a mano (manually_available?).
  # No aplica a productos que se preparan antes (Sandwich): su pan y aderezo
  # ya se descontaron al prepararlos.
  def available
    self[:available] && !OptionChoice.sold_out_ids.include?(id)
  end
  alias_method :available?, :available

  def manually_available? = self[:available]

  # "Sin endulzante", "Sin aderezo": no hay sobres que contar.
  def countable? = !name.to_s.strip.match?(/\Asin\b/i)

  # Agotada por stock: su insumo (o uno de los que descuenta) está en 0 o menos,
  # contando sus marcas alternas. También si su insumo se archivó (Strudel):
  # venderla no descontaría nada.
  # Una sola consulta por petición.
  def self.sold_out_ids
    Current.sold_out_choice_ids ||= connection.select_values(<<~SQL).to_set
      SELECT oc.id FROM option_choices oc
      JOIN option_groups og ON og.id = oc.option_group_id
      JOIN products p ON p.id = og.product_id
      WHERE oc.active = 1 AND COALESCE(p.batch_production, 0) = 0
        AND (EXISTS (SELECT 1 FROM ingredients i
                     WHERE i.id = oc.ingredient_id
                       AND (i.archived_at IS NOT NULL OR i.stock + (SELECT COALESCE(SUM(alt.stock), 0) FROM ingredients alt
                                    WHERE alt.alternate_of_id = i.id AND alt.archived_at IS NULL AND alt.stock > 0) <= 0))
          OR EXISTS (SELECT 1 FROM option_choice_ingredients oci JOIN ingredients i ON i.id = oci.ingredient_id
                     WHERE oci.option_choice_id = oc.id AND i.archived_at IS NULL
                       AND i.stock + (SELECT COALESCE(SUM(alt.stock), 0) FROM ingredients alt
                                    WHERE alt.alternate_of_id = i.id AND alt.archived_at IS NULL AND alt.stock > 0) <= 0))
    SQL
  end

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
