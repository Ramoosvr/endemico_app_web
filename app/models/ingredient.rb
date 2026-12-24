class Ingredient < ApplicationRecord
  UNITS = %w[pza g kg ml l].freeze

  CATEGORIES = %w[
    vasos
    tapas_mangas
    leches
    cafe_polvos
    comida
    salsas_cremas
    congelados
    extras
    otros
  ].freeze

  # Cups, lids and sleeves: consumed from stock but not shown to the barista
  # in the "Incluye" list of the order pop-up.
  PACKAGING_CATEGORIES = %w[vasos tapas_mangas].freeze

  CATEGORY_LABELS = {
    "vasos"         => "Vasos",
    "tapas_mangas"  => "Tapas y mangas",
    "leches"        => "Leches",
    "cafe_polvos"   => "Café y polvos",
    "comida"        => "Comida",
    "salsas_cremas" => "Salsas y cremas",
    "congelados"    => "Congelados",
    "extras"        => "Endulzantes y desechables",
    "otros"         => "Otros"
  }.freeze

  # Created in the POS: gets a code so the Matriz sheet can pick it up.
  after_create :assign_pos_code, if: -> { external_id.blank? }
  # A cost typed by hand in the POS replaces the precise Matriz one.
  before_save -> { self.unit_cost = cost_per_unit }, if: -> { cost_per_unit_changed? && !unit_cost_changed? }

  normalizes :name, with: ->(n) { n.to_s.strip }

  has_many :product_ingredients, dependent: :destroy
  has_many :products, through: :product_ingredients
  has_many :option_choice_ingredients, dependent: :destroy
  has_many :recipe_lines, dependent: :restrict_with_error
  has_many :inventory_movements, dependent: :restrict_with_error
  has_many :cost_lots, dependent: :restrict_with_error

  # Diego (14 dic): "misma cosa, otra marca". Una marca alterna (Yogurt oikos)
  # cuelga del insumo principal (Yogurt Griego Kirkland), que es el que usan
  # las recetas. Al vender, primero se acaba la alterna y luego el principal.
  belongs_to :alternate_of, class_name: "Ingredient", optional: true, inverse_of: :alternates
  has_many :alternates, class_name: "Ingredient", foreign_key: :alternate_of_id, inverse_of: :alternate_of,
                        dependent: :nullify

  # An archived insumo (old catalog) doesn't hold its name: it is renamed
  # "Lechuga (archivado 43)" so a new "Lechuga" can be created, as Matriz does.
  before_validation :free_name_from_archived, if: -> { name.present? && (new_record? || will_save_change_to_name?) && !archived? }

  validates :name, presence: true, uniqueness: { case_sensitive: false, message: "Ya existe otro insumo activo llamado \"%{value}\": búscalo en Stock y edítalo" }
  validates :unit, presence: true, inclusion: { in: UNITS }
  validates :category, inclusion: { in: CATEGORIES }
  # Stock may go below zero: a sale is never blocked, and a negative number
  # shows that the last count or a recipe needs checking.
  validates :stock, numericality: true
  validates :min_stock, :cost_per_unit,
            numericality: { greater_than_or_equal_to: 0 }
  validate :alternate_of_is_a_main_insumo, if: -> { alternate_of_id.present? && will_save_change_to_alternate_of_id? }

  # An insumo resold as is (Concha, Pie, refrescos) has its own product in
  # Main: renaming or archiving the insumo carries over to that product.
  after_update :sync_resale_products, if: -> { saved_change_to_name? || saved_change_to_archived_at? }

  scope :active,       -> { where(archived_at: nil) }
  scope :archived,     -> { where.not(archived_at: nil) }
  scope :ordered,      -> { active.order(Arel.sql("LOWER(name)")) }
  scope :by_section,   -> { active.order(:section_position, :position, Arel.sql("LOWER(name)")) }
  # Con marcas alternas, lo que hay es el principal más sus alternas.
  ALTERNATES_STOCK_SQL = "(SELECT COALESCE(SUM(alt.stock), 0) FROM ingredients alt " \
                         "WHERE alt.alternate_of_id = ingredients.id AND alt.archived_at IS NULL AND alt.stock > 0)".freeze
  scope :below_min,    -> { active.where("ingredients.stock + #{ALTERNATES_STOCK_SQL} < ingredients.min_stock") }

  # Cost of one unit (1 ml, 1 g, 1 pza). Prefers the precise Matriz value.
  def effective_unit_cost
    (unit_cost.presence || cost_per_unit).to_d
  end

  # Secciones que existen en la hoja Inventario de Matriz, en su orden.
  # Solo cuentan los insumos que vinieron de la hoja (no los creados en el POS).
  def self.matriz_sections
    active.where.not(section: [ nil, "" ])
          .where.not(external_id: nil).where(created_in_pos: false)
          .group(:section).order(Arel.sql("MIN(section_position)")).pluck(:section)
  end

  def category_label
    CATEGORY_LABELS[category] || "Otros"
  end

  # Section from the Matriz sheet ("LECHES Y LÁCTEOS"), or the old category.
  def section_label
    section.presence || category_label
  end

  # Diego (11/12): un insumo creado en el POS recibe un código de su sección
  # de Matriz, igual que los de la hoja (POLVOS… → POL-14). Nunca reusa un
  # código, ni uno de un insumo archivado. Sin sección: siguiente "POS-".
  def assign_pos_code
    update_columns(external_id: self.class.next_code_for(section), created_in_pos: true)
  end

  # Prefijo: el que más usan los insumos de esa sección (JARABES → TES);
  # si no hay, las 3 primeras letras de la sección, como el Apps Script de
  # Matriz. Número: el siguiente libre, con dos dígitos.
  def self.next_code_for(section)
    prefix = section.blank? ? "POS" : where(section: section).where.not(external_id: nil)
               .pluck(:external_id).filter_map { |c| c[/\A([A-Z]{3})-\d+\z/, 1] }
               .tally.max_by { |_, n| n }&.first
    prefix ||= I18n.transliterate(section.to_s).upcase.gsub(/[^A-Z]/, "")[0, 3].presence || "POS"

    used = where("external_id LIKE ?", "#{prefix}-%").pluck(:external_id)
             .filter_map { |c| c[/\A#{prefix}-(\d+)\z/, 1]&.to_i }
    n = (used.max || 0) + 1
    format("%s-%02d", prefix, n)
  end

  def alternate_of_is_a_main_insumo
    main = alternate_of
    if main.nil? || main.archived?
      errors.add(:base, "La marca principal no existe o está archivada")
    elsif main.id == id
      errors.add(:base, "Un insumo no puede ser marca alterna de sí mismo")
    elsif main.alternate?
      errors.add(:base, "#{main.name} ya es marca alterna de #{main.alternate_of&.name}: liga con ese")
    elsif persisted? && alternates.exists?
      errors.add(:base, "Este insumo ya tiene sus propias marcas alternas: no puede ser alterna de otro")
    elsif main.unit != unit
      errors.add(:base, "#{main.name} se mide en #{main.unit} y este en #{unit}: deben medirse igual")
    end
  end

  def free_name_from_archived
    Ingredient.archived.where.not(id: id).where("LOWER(name) = ?", name.downcase).find_each do |old|
      old.update_columns(name: "#{old.name} (archivado #{old.id})")
    end
  end

  def sync_resale_products
    Catalog::SellIngredient.sync_from(self, renamed: saved_change_to_name?, archive_changed: saved_change_to_archived_at?)
  end

  def archived?
    archived_at.present?
  end

  # Ya está en la hoja Inventario: nombre, marca, unidad, precios, tienda,
  # sección y mínimo (columna MINIMO EN STOCK) se editan en Matriz; en el POS
  # solo el stock.
  def managed_by_matriz?
    matriz_seen_at.present?
  end

  MATRIZ_FIELDS = %i[name section brand package_size package_price unit cost_per_unit supplier min_stock].freeze

  # Changes the stock by `delta` (negative = goes out) and records why.
  # Locks the row so two sales at once cannot overwrite each other.
  # Devuelve el movimiento creado. extra: columnas más (costo y proveedor de una entrada).
  def apply_movement!(delta, kind:, order: nil, order_item: nil, user: nil, note: nil, **extra)
    with_lock do
      old_stock = stock.to_d
      new_stock = old_stock + delta.to_d
      update_columns(stock: new_stock, updated_at: Time.current)
      movement = inventory_movements.create!(
        kind: kind, quantity: delta, stock_after: new_stock, unit_cost: effective_unit_cost,
        order: order, order_item: order_item, user: user, note: note, **extra.slice(:cost, :supplier, :supplier_payment, :arrival_ticket, :expires_on, :drink_test)
      )
      Inventory::Lots.record!(self, movement)
      StockAlert.ingredient(self, old_stock, new_stock) unless archived?
      movement
    end
  end

  def stock_ratio
    return 1.0 if min_stock.to_d.zero?
    (total_stock / min_stock.to_d).to_f
  end

  def below_min?
    total_stock < min_stock.to_d
  end

  def alternate?
    alternate_of_id.present?
  end

  # Marcas alternas activas, en el orden en que se gastan: primero la que
  # llegó más reciente.
  def active_alternates
    alternates.select { |a| !a.archived? }.sort_by { |a| [ -(a.last_arrival_at || a.created_at).to_f, a.id ] }
  end

  # Lo que hay de este insumo contando sus marcas alternas (solo las que tienen).
  def total_stock
    stock.to_d + active_alternates.sum { |a| [ a.stock.to_d, 0 ].max }
  end

  # Saca `amount` (positivo) para una venta o preparación. Con marcas alternas
  # se acaba primero la alterna con stock (Diego 14 dic: "primero se acabe el
  # nuevo que se metió") y lo que falte sale del principal, aunque quede en
  # negativo. Una venta puede repartirse: 30 g de oikos + 100 g de Kirkland.
  # Devuelve los movimientos creados.
  def consume!(amount, kind:, **opts)
    left = amount.to_d
    return [] unless left.positive?
    movements = []
    active_alternates.each do |alt|
      break unless left.positive?
      alt.with_lock do
        take = [ left, alt.stock.to_d ].min
        next unless take.positive?
        movements << alt.apply_movement!(-take, kind: kind, **opts)
        left -= take
      end
    end
    movements << apply_movement!(-left, kind: kind, **opts) if left.positive?
    movements
  end

  # Caducidad (Diego, 13 dic): todo lo que llega lleva fecha, menos lo que no
  # caduca. tracks_expiry nil = según la sección; true/false lo fija a mano.
  NO_EXPIRY_SECTIONS = /DESECHABLE|COMPLEMENTO|EQUIPO|LIMPIEZA/i
  NO_EXPIRY_NAMES = /\bhielo\b/i
  def expires?
    return tracks_expiry unless tracks_expiry.nil?
    !section_label.to_s.match?(NO_EXPIRY_SECTIONS) && !name.to_s.match?(NO_EXPIRY_NAMES)
  end

  # Diego (12/12): el pan dulce se renueva mínimo cada 3 días.
  def renews?
    renew_every_days.to_i.positive?
  end

  # Last time more came in: "Llegó mercancía", or a count/first load that
  # went up (before Llegó mercancía the pan was captured as a count).
  ARRIVAL_KINDS = %w[compra ajuste carga_inicial].freeze
  def last_arrival_at
    inventory_movements.where(kind: ARRIVAL_KINDS).where("quantity > 0").maximum(:created_at)
  end

  # Nothing new arrived in `renew_every_days` days: it has to be renewed,
  # even if there are pieces left.
  def needs_renewal?(now = Time.current)
    return false unless renews?
    last = last_arrival_at
    last.nil? || last <= now - renew_every_days.days
  end
end
