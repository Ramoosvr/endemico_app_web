# Una bebida nueva que se probó en la barra ("Pruebas y cortesías" → Nueva bebida).
# Lo que salió del stock son movimientos "prueba"; no es venta ni merma.
class DrinkTest < ApplicationRecord
  class Invalid < StandardError; end

  MAX_LINES = 30

  belongs_to :user
  belongs_to :annulled_by, class_name: "User", optional: true
  has_many :lines, -> { order(:id) }, class_name: "DrinkTestLine", dependent: :restrict_with_error, inverse_of: :drink_test
  has_many :inventory_movements, dependent: :restrict_with_error

  normalizes :name, :note, with: ->(v) { v.to_s.squish.presence }

  validates :name, presence: { message: "Escribe cómo se llama la bebida" }, length: { maximum: 80 }
  validates :note, length: { maximum: 200 }

  scope :live, -> { where(annulled_at: nil) }

  # rows: [{ ingredient_id:, amount:, unit: }] del stock, o
  #       [{ name:, amount:, unit:, cost: }] de algo que no está en el stock.
  # Guarda la prueba y descuenta todo junto, o nada si algo está mal.
  def self.register!(user:, name:, note:, rows:)
    raise Invalid, "Agrega al menos una cosa que lleve la bebida." if rows.blank?
    raise Invalid, "Son demasiadas cosas en una bebida (máximo #{MAX_LINES})." if rows.size > MAX_LINES

    transaction do
      test = create!(user: user, name: name, note: note)
      units = DrinkUnits.new
      rows.each { |row| test.add_line!(row.to_h.symbolize_keys, units) }
      raise Invalid, "Agrega al menos una cosa que lleve la bebida." if test.lines.empty?
      test.update!(cost: test.lines.sum(&:cost))
      test
    end
  rescue ActiveRecord::RecordInvalid => e
    raise Invalid, "#{e.record.errors.map(&:message).join('. ')}."
  end

  def add_line!(row, units)
    row[:ingredient_id].present? ? add_stock_line!(row, units) : add_outside_line!(row)
  end

  # Regresa todo al stock. No borra nada: queda la prueba tachada.
  def annul!(by:)
    with_lock do
      return false if annulled_at
      inventory_movements.where("quantity < 0").includes(:ingredient).order(:id).to_a.each do |m|
        m.ingredient.apply_movement!(-m.quantity, kind: "prueba", user: by, drink_test: self,
                                     note: "Se anuló la prueba de #{name}")
      end
      update!(annulled_at: Time.current, annulled_by: by)
    end
  end

  def annulled? = annulled_at.present?

  # Lo gastado por insumo en varias pruebas: [[insumo, cantidad, pesos], …], lo más caro primero.
  def self.usage(tests)
    tests.flat_map(&:lines).select(&:ingredient).group_by(&:ingredient)
         .map { |ing, l| [ ing, l.sum { |x| x.amount.to_d }, l.sum { |x| x.cost.to_d } ] }
         .sort_by { |ing, _, cost| [ -cost, ing.name ] }
  end

  private

  def add_stock_line!(row, units)
    ing = Ingredient.active.find_by(id: row[:ingredient_id])
    raise Invalid, "Uno de los insumos ya no está en el stock. Quítalo y elígelo otra vez." if ing.nil?
    entered = self.class.number(row[:amount])
    raise Invalid, "Escribe cuánto lleva de #{ing.name}." unless entered&.positive?
    factor = units.for(ing)[row[:unit].to_s]
    raise Invalid, "Elige en qué se mide #{ing.name}." if factor.nil?

    amount = (entered * factor).round(3)
    raise Invalid, "Escribe cuánto lleva de #{ing.name}." unless amount.positive?
    # Con marca alterna (Yogurt oikos) se gasta primero esa, igual que en una venta.
    moves = ing.consume!(amount, kind: "prueba", user: user, drink_test: self, note: "Prueba: #{name}")
    lines.create!(ingredient: ing, name: ing.name, entered_amount: entered, entered_unit: row[:unit], amount: amount,
                  cost: moves.sum(0.to_d) { |m| -m.quantity.to_d * m.unit_cost.to_d }.round(2))
  end

  def add_outside_line!(row)
    label = row[:name].to_s.squish
    raise Invalid, "Escribe qué es lo que no está en el stock." if label.blank?
    entered = self.class.number(row[:amount])
    raise Invalid, "Escribe cuánto lleva de #{label}." unless entered&.positive?
    raise Invalid, "Elige en qué se mide #{label}." unless DrinkUnits::OUTSIDE.include?(row[:unit].to_s)
    cost = row[:cost].present? ? self.class.number(row[:cost]) : 0
    raise Invalid, "Revisa lo que costó #{label}." if cost.nil? || cost.negative?
    lines.create!(name: label, entered_amount: entered, entered_unit: row[:unit], cost: cost)
  end

  # "1,5" y "1.5" son lo mismo; nil si no es un número razonable.
  def self.number(value)
    n = BigDecimal(value.to_s.strip.tr(",", "."), exception: false)
    n if n&.finite? && n.abs < 100_000
  end
end
