class OptionGroup < ApplicationRecord
  SELECTION_MODES = %w[single multiple counter].freeze
  SIZE_NAMES = [ "tamaño", "tamano" ].freeze
  # Diego (19/12): en "Endulzante" se elige 1 o 2 sobres de la opción
  # (Splenda ×2). Cada sobre descuenta lo de su fila en Equivalencias POS.
  SACHET_NAMES = [ "endulzante" ].freeze
  MAX_SACHETS = 2
  # Diego (19/12): cada sobre es de 1 g, sea cual sea el endulzante.
  SACHET_GRAMS = 1

  belongs_to :product
  has_many :option_choices, -> { where(active: true).order(:position, :id) }, dependent: :destroy, inverse_of: :option_group

  # The form always sends empty "Nueva opción" rows with a price of 0 and an
  # unchecked "default" box, so :all_blank would keep them. A new row with no
  # name is just an unused blank row.
  accepts_nested_attributes_for :option_choices, allow_destroy: true,
                                reject_if: ->(attrs) { attrs["id"].blank? && attrs["name"].to_s.strip.blank? }

  validates :name, presence: true
  validates :selection_mode, inclusion: { in: SELECTION_MODES }
  validates :max_choices, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :included_choices, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :extra_choice_price, numericality: { greater_than_or_equal_to: 0 }

  scope :ordered, -> { order(:position, :id) }

  def single?   = selection_mode == "single"
  def multiple? = selection_mode == "multiple"
  # "− n +" stepper. With one choice it is a plain counter ("Shot extra");
  # with several, the choices are the flavor to pick ("Pump extra: Vainilla").
  def counter?  = selection_mode == "counter"

  # Size groups ("Tamaño") show as big buttons with the full price.
  def size? = single? && SIZE_NAMES.include?(name.to_s.strip.downcase)

  # Las opciones que ve el barista al cobrar. En un grupo "solo lo que hay"
  # (Pan dulce · Pan) las que no tienen piezas no salen; en los demás salen
  # en gris como "agotado".
  def visible_choices
    only_in_stock? ? option_choices.select(&:available) : option_choices
  end

  # The choice preselected in the pop-up: the default one if it is available,
  # otherwise the first available one for required groups, unless the group
  # has preselect_first off (Sandwich "Aderezo"): then it starts empty.
  def preselected_choice
    available = option_choices.select(&:available)
    available.find(&:default_selected) ||
      (required && single? && preselect_first? ? available.first : nil)
  end

  # A required choice that starts empty: the barista has to pick one.
  # (Required "elegir varias" groups with nothing marked by default too.)
  def must_pick?
    return false unless required && option_choices.any?(&:available)
    return preselected_choice.nil? if single?
    multiple? && option_choices.none? { |oc| oc.default_selected && oc.available }
  end

  # "Elegir varias" limits: Sandwich "Aderezo" = up to 3, 1 included, +$10 each extra.
  def max_picks = (max_choices if multiple? && max_choices.to_i > 0)
  def charges_extra_picks? = multiple? && extra_choice_price.to_d > 0

  # What the n-th pick (0-based) of this choice costs.
  def pick_price(choice, index)
    price = choice.extra_price.to_d
    price += extra_choice_price.to_d if charges_extra_picks? && index >= included_choices.to_i
    price
  end

  # "Endulzante": la opción elegida lleva cuántos sobres (1 o 2).
  def sachets? = single? && SACHET_NAMES.include?(name.to_s.strip.downcase)

  # Cuántas de la misma opción se pueden pedir (1 salvo los sobres).
  def max_per_choice = sachets? ? MAX_SACHETS : 1

  # Sobres de una opción: "Sin endulzante" siempre es 1; las demás de 1 a max.
  def sachet_count(choice, wanted)
    return 1 unless sachets? && choice&.countable?
    wanted.to_i.clamp(1, max_per_choice)
  end

  # Required groups go at the top of the pop-up; the rest go under "Extras".
  def extra? = counter? || !required
end
