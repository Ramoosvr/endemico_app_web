class OrderItem < ApplicationRecord
  belongs_to :order
  belongs_to :product

  has_many :removed_ingredients, class_name: "OrderItemRemovedIngredient", dependent: :destroy, inverse_of: :order_item
  has_many :extras, class_name: "OrderItemExtra", dependent: :destroy, inverse_of: :order_item
  has_many :chosen_options, class_name: "OrderItemOptionChoice", dependent: :destroy, inverse_of: :order_item

  has_many :inventory_movements

  # nil = sold before recipes existed; "ok"; "sin_receta"; "error".
  INVENTORY_STATUSES = %w[ok sin_receta error].freeze

  # Cuentas abiertas: mandado a barra y todavía sin hacer.
  scope :to_make, -> { where.not(sent_at: nil).where(prepared_at: nil) }

  validates :quantity, numericality: { only_integer: true, greater_than: 0 }

  def recalc_line_total!
    extras_sum  = extras.sum(:extra_price)
    options_sum = chosen_options.sum("extra_price * quantity")
    mods = extras_sum + options_sum
    # Cortesía de barista: guarda su costo en unit_price y extras, pero no cobra nada.
    # Bebida gratis de la app (sellos, promo o regalo): tampoco se cobran los extras
    # (leche vegetal, shots, proteína). Pedido de Diego, 19/12. El inventario se descuenta igual.
    self.modifiers_price = mods
    # Promo navideña: el descuento lo pone Orders::ChristmasPromo al recalcular el pedido.
    update!(modifiers_price: mods, line_total: [ gross_total - promo_discount.to_d, 0.to_d ].max)
  end

  # Lo que costaría la línea sin promo navideña (0 si es cortesía o premio de la app),
  # ya con el descuento por producto que eligió el barista (10%, 20%…).
  def gross_total
    return 0.to_d if staff_courtesy? || reward.present?
    (list_total - discount_amount).round(2)
  end

  # Precio de lista de la línea, sin ningún descuento.
  def list_total
    (unit_price.to_d + modifiers_price.to_d) * quantity.to_i
  end

  def to_make? = sent_at.present? && prepared_at.nil?

  def discounted? = discount_percent.to_d.positive?

  # Lo que se descontó por el % de descuento.
  def discount_amount
    return 0.to_d unless discounted?
    (list_total * discount_percent.to_d / 100).round(2)
  end

  # "20%" o "12.5%"
  def discount_label
    pct = discount_percent.to_d
    "#{pct == pct.to_i ? pct.to_i : pct.round(2).to_s('F')}%"
  end

  # Pendientes: el pan va junto al nombre ("Sandwich bagel", "Sandwich masa madre")
  # para que el barista lo vea de un vistazo. Pedido de Diego, 12/12.
  def kitchen_name
    bread = bread_choice&.choice_name.to_s.strip.sub(/\Apan de /i, "")
    bread.present? ? "#{product.name} #{bread.downcase}" : product.name
  end

  # Igual que modifier_lines, pero sin el pan (ya va en kitchen_name).
  def kitchen_modifier_lines
    bread = bread_choice
    return modifier_lines unless bread

    modifier_lines - [ bread.label ]
  end

  # La leche que se eligió ("Deslactosada light"), o nil si no lleva grupo Leche.
  def milk_choice
    chosen_options.find { |c| c.option_group_name.to_s.strip.casecmp?("Leche") }&.choice_name
  end

  def modifier_lines
    lines = []
    removed_ingredients.each { |r| lines << "sin #{r.ingredient_name}" }
    extras.each               { |e| lines << "+ #{e.ingredient_name}" }
    chosen_options.each do |c|
      # Regular coffee is the norm; only "Descafeinado" needs to be seen.
      next if c.option_group_name.to_s.strip.casecmp?("Café") && c.choice_name.to_s.strip.casecmp?("Normal")
      lines << c.label
    end
    lines
  end

  private

  def bread_choice
    chosen_options.find { |c| c.option_group_name.to_s.strip.casecmp?("Pan") }
  end
end
