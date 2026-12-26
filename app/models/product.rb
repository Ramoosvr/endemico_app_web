class Product < ApplicationRecord
  has_many :productions, dependent: :restrict_with_error
  KINDS = %w[bebida comida postre].freeze

  SUBKINDS = {
    "bebida" => %w[cafe_negro cafe_con_leche chai_caliente chai_frio frios especiales frappes tes refreshers refrescos otro],
    "comida" => %w[otro],
    "postre" => %w[otro]
  }.freeze

  SUBKIND_LABELS = {
    "cafe_negro"     => "Café negro",
    "cafe_con_leche" => "Café con leche",
    "chai_caliente"  => "Chai caliente",
    "chai_frio"      => "Chai frío",
    "frios"          => "Fríos",
    "especiales"     => "Especiales",
    "frappes"        => "Frappés",
    "tes"            => "Tés y tisanas",
    "refreshers"     => "Refreshers",
    "refrescos"      => "Refrescos",
    "otro"           => "Otro"
  }.freeze

  has_one_attached :photo

  has_many :product_ingredients, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :product
  has_many :ingredients, through: :product_ingredients
  has_many :recipe_lines, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :product
  has_many :option_groups, -> { where(active: true).order(:position, :id) }, dependent: :destroy, inverse_of: :product

  attr_accessor :ingredients_list

  after_save :sync_ingredients_list, if: -> { @ingredients_list_assigned }

  validates :name, presence: true
  validates :kind, presence: true, inclusion: { in: KINDS }
  validates :cost, numericality: { greater_than_or_equal_to: 0 }
  validates :price, numericality: { greater_than_or_equal_to: 0 }
  validates :fixed_cost, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  # Fixed cost (Matriz "Costo Total" or typed by hand) is the cost; cleared,
  # the cost goes back to the recipe's.
  before_save :apply_fixed_cost, if: :will_save_change_to_fixed_cost?
  after_update :alert_low_stock, if: -> { batch_production? && saved_change_to_stock? }
  validates :stock, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :active,   -> { where(active: true) }
  scope :bebidas,  -> { where(kind: "bebida").order(:name) }
  scope :comidas,  -> { where(kind: "comida").order(:name) }
  scope :postres,  -> { where(kind: "postre").order(:name) }
  scope :featured, -> { where(featured: true).order(:name) }

  def subkind_label
    SUBKIND_LABELS[subkind] || "Otro"
  end

  def margin
    price.to_d - cost.to_d
  end

  def food?
    kind == "comida"
  end

  def drink?
    kind == "bebida"
  end

  def dessert?
    kind == "postre"
  end

  def customizable?
    product_ingredients.any? || option_groups.any?
  end

  def ingredients_list=(value)
    @ingredients_list_assigned = true
    @ingredients_list = value.to_s
  end

  def ingredients_list
    return @ingredients_list if @ingredients_list
    product_ingredients.includes(:ingredient).defaults.map { |pi| pi.ingredient.name }.join("\n")
  end

  # Prepared products (Sandwich) never show "Agotado": with none prepared
  # they are made on the spot and the sale deducts the whole recipe.
  def sellable?
    return true if batch_production?
    # Pan dulce sin ningún pan en stock.
    return false if option_groups.any? { |g| g.only_in_stock? && g.visible_choices.empty? }
    stock.to_i.positive? && !Product.sold_out_piece_ids.include?(id)
  end

  # Productos "de pieza" (refrescos, aguas, pan…) agotados: descuentan una sola
  # pieza de un solo insumo y ese insumo (con sus marcas alternas) está en 0 o
  # menos. Se ven en gris y no se pueden picar (Diego 14/12: se vendió una
  # San Pellegrino que no había). Las bebidas preparadas y los productos con
  # opciones (Pie, Pan dulce: ahí se agota cada sabor) no se bloquean.
  # Una sola consulta por petición.
  def self.sold_out_piece_ids
    Current.sold_out_product_ids ||= connection.select_values(<<~SQL).map(&:to_i).to_set
      SELECT p.id FROM products p
      JOIN recipe_lines rl ON rl.product_id = p.id
      JOIN ingredients i ON i.id = rl.ingredient_id
      WHERE p.active = 1 AND COALESCE(p.batch_production, 0) = 0
        AND i.unit = 'pza' AND i.archived_at IS NULL
        AND (SELECT COUNT(*) FROM recipe_lines r2 WHERE r2.product_id = p.id) = 1
        AND NOT EXISTS (SELECT 1 FROM option_groups og WHERE og.product_id = p.id AND og.active = 1)
        AND i.stock + (SELECT COALESCE(SUM(alt.stock), 0) FROM ingredients alt
                       WHERE alt.alternate_of_id = i.id AND alt.archived_at IS NULL AND alt.stock > 0) <= 0
    SQL
  end

  def suggested_extra_price
    base = (price.to_d * BigDecimal("0.10"))
    rounded = (base / 5).ceil * 5
    [ rounded, BigDecimal("5") ].max
  end

  private

  def alert_low_stock
    before, after = saved_change_to_stock
    StockAlert.product(self, before.to_i, after.to_i)
  end

  def sync_ingredients_list
    names = @ingredients_list.to_s.split(/[\n,]+/).map { |s| s.strip }.reject(&:blank?).uniq { |s| s.downcase }
    desired = names.map { |n| Ingredient.find_by("LOWER(name) = ?", n.downcase) || Ingredient.create!(name: n) }

    current_defaults = product_ingredients.where(default_included: true).includes(:ingredient).to_a
    keep_ids = desired.map(&:id)

    current_defaults.each do |pi|
      pi.destroy unless keep_ids.include?(pi.ingredient_id)
    end

    existing_ids = current_defaults.map(&:ingredient_id)
    desired.each_with_index do |ing, idx|
      next if existing_ids.include?(ing.id)
      product_ingredients.create!(
        ingredient: ing,
        default_included: true,
        extra_price: suggested_extra_price,
        position: idx
      )
    end
  end


  def apply_fixed_cost
    if fixed_cost.present?
      self.cost = fixed_cost
    elsif persisted? && recipe_lines.any?
      self.cost = Costing::RecipeCost.for(self).round(2)
    end
  end
end
