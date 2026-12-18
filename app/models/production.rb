# Preparación (pantalla "Preparación" de los baristas). Dos tipos:
#
# - "sandwich": "Sandwich × 8 con Baguette". Descuenta la receta de 8
#   sándwiches sin el aderezo (más el pan elegido) y suma 8 al contador de
#   preparados del producto. Al venderlo solo se descuenta el aderezo que se
#   eligió (Order#complete!).
# - "aderezo": "Pesto, salieron 435 g, sobraron 40 g" o "Cold Brew preparado,
#   salieron 2000 ml". El barista elige si el sobrante del lote anterior se
#   queda (el stock queda en sobrante + lo que salió) o se va a merma (el stock
#   queda en lo que salió). Se descuentan los insumos de la tarjeta de Matriz
#   (por gramo o ml). Los campos se llaman grams pero van en la unidad del insumo.
class Production < ApplicationRecord
  MAX_QUANTITY = 200
  MAX_GRAMS = 20_000
  KINDS = %w[sandwich aderezo].freeze
  # Groups deducted when the prepared sandwich is SOLD (the customer picks).
  SALE_SLOTS = %w[aderezo].freeze
  NOTE_PREFIXES = [ "Preparación", "Producción" ].freeze

  belongs_to :product, optional: true
  belongs_to :user
  belongs_to :annulled_by_user, class_name: "User", optional: true
  belongs_to :output_ingredient, class_name: "Ingredient", optional: true
  belongs_to :bread_choice, class_name: "OptionChoice", optional: true

  validates :kind, inclusion: { in: KINDS }
  with_options if: :sandwich? do
    validates :quantity, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_QUANTITY,
                                         message: "Escribe cuántos preparaste (de 1 a #{MAX_QUANTITY})" }
    validate :product_is_batch, on: :create
    validate :bread_is_valid, on: :create
    validate :extras_are_valid, on: :create
  end
  with_options if: :aderezo? do
    validates :grams, numericality: { greater_than: 0, less_than_or_equal_to: MAX_GRAMS,
                                      message: "Escribe cuánto salió" }
    validates :leftover_grams, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: MAX_GRAMS,
                                               message: "Escribe cuánto sobró del anterior (0 si no sobró nada)" }
    validate :aderezo_has_recipe, on: :create
    validate :leftover_destination_chosen, on: :create
  end

  # Set by the form: "keep" / "merma". Required only when something was left.
  attr_accessor :leftover_destination

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  def sandwich? = kind == "sandwich"
  def aderezo?  = kind == "aderezo"
  def annulled? = annulled_at.present?

  # Aderezos the baristas prepare: those with a recipe from Matriz.
  # Aderezos to prepare: the ones with a Matriz recipe plus any insumo chosen
  # as an option of an "Aderezo" group of a batch product (Sandwich), so an
  # insumo added there from Productos shows up here too.
  def self.aderezos
    Ingredient.active.where(id: PreparationLine.select(:output_ingredient_id))
              .or(Ingredient.active.where(id: aderezo_choice_ingredient_ids))
              .order(:position, :name)
  end

  def self.aderezo_choice_ingredient_ids
    groups = OptionGroup.where(active: true, product_id: Product.where(active: true, batch_production: true).select(:id))
                        .where("LOWER(TRIM(name)) LIKE 'aderezo%'")
    OptionChoice.where(active: true, option_group_id: groups.select(:id)).where.not(ingredient_id: nil).select(:ingredient_id)
  end

  # "g" or "ml": the unit the prepared insumo is counted in.
  def self.unit_for(ingredient)
    %w[ml l].include?(ingredient&.unit.to_s.strip.downcase) ? "ml" : "g"
  end

  def self.has_recipe?(ingredient)
    PreparationLine.where(output_ingredient_id: ingredient.id).exists?
  end

  # The "Pan" group of a batch product (Sandwich), if it has one.
  def self.bread_group(product)
    product.option_groups.find { |g| g.name.to_s.strip.casecmp?("pan") }
  end

  # What one prepared piece uses: the recipe without the sale slots
  # (aderezo), plus the bread picked.
  # Groups asked when preparing besides the bread: "elegir varias" groups that
  # are not sold-time slots (Sandwich · Verduras). Aderezo is picked when sold.
  def self.prep_groups(product)
    product.option_groups.select do |g|
      g.multiple? && !SALE_SLOTS.include?(g.name.to_s.strip.downcase) && !g.name.to_s.strip.casecmp?("pan")
    end
  end

  # extras: the picked choices of prep_groups; nil = the ones marked by default.
  def self.piece_amounts(product, bread_choice = nil, extras = nil)
    picks = []
    if bread_choice
      picks << Costing::RecipeCost::Pick.new(option_group_name: bread_choice.option_group.name,
                                             choice_name: bread_choice.name, option_choice: bread_choice, quantity: 1)
    end
    extras ||= prep_groups(product).flat_map { |g| g.option_choices.select { |c| c.default_selected && c.available } }
    extras.each do |c|
      picks << Costing::RecipeCost::Pick.new(option_group_name: c.option_group.name, choice_name: c.name, option_choice: c, quantity: 1)
    end
    item = Costing::RecipeCost::Item.new(product: product, quantity: 1, chosen_options: picks,
                                         removed_ingredients: [], extras: [])
    Inventory::Deduction.for(item, skip_slots: SALE_SLOTS).amounts
  end

  # How many more can be made with what is in inventory: the base recipe,
  # the breads (each one counts on its own) and the aderezos (each pick
  # uses the recipe line quantity) — the one that runs out first wins.
  # Breads or aderezos without an insumo don't limit it.
  def self.can_make(product)
    limits = []
    piece_amounts(product).each do |ing, amount|
      next unless amount.to_d.positive?
      limits << (ing.stock.to_d / amount.to_d).floor
    end

    breads = bread_group(product)&.option_choices&.select(&:available).to_a
    bread_counts = breads.filter_map do |c|
      ocis = c.option_choice_ingredients.select { |o| o.ingredient && !o.ingredient.archived? && o.quantity_per_unit.to_d.positive? }
      next if ocis.empty?
      ocis.map { |o| (o.ingredient.stock.to_d / o.quantity_per_unit.to_d).floor }.min
    end
    limits << bread_counts.sum { |n| [ n, 0 ].max } if bread_counts.any?

    SALE_SLOTS.each do |slot|
      line = product.recipe_lines.find { |l| l.slot.to_s.strip.casecmp?(slot) }
      group = product.option_groups.find { |g| g.name.to_s.strip.casecmp?(slot) }
      next unless line && group
      ings = group.option_choices.select(&:available).map { |c| c.ingredient || line.ingredient }.compact.uniq
      next if ings.empty?
      limits << ings.sum { |ing| [ (ing.stock.to_d / line.quantity.to_d).floor, 0 ].max }
    end

    [ limits.min || 0, 0 ].max.to_i
  end

  # Cost of one prepared piece with the default bread (for merma value).
  def self.unit_cost(product)
    bread = bread_group(product)&.preselected_choice || bread_group(product)&.option_choices&.find(&:available)
    piece_amounts(product, bread).sum(0.to_d) { |ing, amount| amount.to_d * ing.effective_unit_cost }
  end

  # Saves and applies it.
  def apply!
    transaction do
      save!
      sandwich? ? apply_sandwich! : apply_aderezo!
    end
    self
  end

  # Undoes a preparation made by mistake. Sandwiches: only while those pieces
  # are still in stock (not sold). Every movement it made is reversed.
  def annul!(by:)
    raise ArgumentError, "Esta preparación ya se anuló" if annulled?
    transaction do
      if sandwich?
        product.with_lock do
          if product.stock.to_i < quantity
            raise ArgumentError, "Ya se vendieron: solo quedan #{product.stock} de #{product.name} y la preparación fue de #{quantity}"
          end
          product.update!(stock: product.stock.to_i - quantity)
        end
      end
      movements.includes(:ingredient).each do |m|
        m.ingredient.apply_movement!(-m.quantity.to_d, kind: m.kind,
                                     user: by, note: "Anulación de #{note_text}")
      end
      Merma.where(reason: leftover_reason).destroy_all if aderezo?
      update!(annulled_at: Time.current, annulled_by_user: by)
    end
  end

  # Movements this preparation made (old "Producción #" ones included).
  def movements
    InventoryMovement.where(NOTE_PREFIXES.map { "note LIKE ?" }.join(" OR "),
                            *NOTE_PREFIXES.map { |p| "#{p} ##{id}:%" })
  end

  def extra_choices
    ids = Array(extra_choice_ids).map(&:to_i)
    ids.empty? ? [] : OptionChoice.unscoped.where(id: ids).includes(:option_group).order(:position, :id).to_a
  end

  # "Baguette · sin Jitomate": what was left out of the prep groups.
  def detail_text
    parts = [ bread_choice&.name ]
    if extra_choice_ids
      chosen = Array(extra_choice_ids).map(&:to_i)
      left_out = product ? self.class.prep_groups(product).flat_map(&:option_choices).reject { |c| chosen.include?(c.id) } : []
      parts << left_out.map { |c| "sin #{c.name.downcase}" }.join(", ").presence
    end
    parts.compact.join(" · ")
  end

  def label
    if sandwich?
      detail = detail_text
      "#{product&.name} × #{quantity}#{" (#{detail})" if detail.present?}"
    else
      "#{output_ingredient&.name} #{fmt(grams)} #{self.class.unit_for(output_ingredient)}"
    end
  end

  def note_text
    "Preparación ##{id}: #{label}"
  end

  # "sobrante se queda 150 g" / "sobrante a merma 150 g" / nil when nothing was left.
  def leftover_text
    return unless aderezo? && leftover_grams.to_d.positive?
    "sobrante #{leftover_kept ? 'se queda' : 'a merma'} #{fmt(leftover_grams)} #{self.class.unit_for(output_ingredient)}"
  end

  private

  def apply_sandwich!
    extras = extra_choice_ids.nil? ? nil : extra_choices
    self.class.piece_amounts(product, bread_choice, extras).each do |ingredient, amount|
      used = amount.to_d * quantity
      next unless used.positive?
      ingredient.consume!(used, kind: "produccion", user: user, note: note_text)
    end
    product.with_lock { product.update!(stock: product.stock.to_i + quantity) }
  end

  def apply_aderezo!
    out = output_ingredient
    out.reload
    # Si estaba en pausa ("por el momento no se hace"), prepararlo lo regresa.
    Roz.unpause!(out.id)
    left = leftover_grams.to_d
    # Los movimientos intermedios pueden dejar el stock en 0 un instante; Remy
    # solo avisa con el stock final (ver StockAlert.ingredient).
    if left.positive? && !leftover_kept
      # 1) What was left of the old batch goes to merma.
      Merma.create!(ingredient: out, user: user, amount: leftover_grams, reason: leftover_reason, skip_stock: true)
      out.apply_movement!(-left, kind: "merma", user: user, note: "#{note_text} · sobrante a merma")
      left = 0.to_d
    end
    # 2) The system stock is set to what is really left (kept leftover or 0):
    #    the difference was a counting gap.
    gap = out.reload.stock.to_d - left
    out.apply_movement!(-gap, kind: "ajuste", user: user, note: "#{note_text} · diferencia con el sistema") unless gap.zero?
    # 3) The ingredients of the new batch, by gram.
    PreparationLine.where(output_ingredient_id: out.id).includes(:ingredient).ordered.each do |line|
      next if line.ingredient.archived?
      used = (line.quantity_per_gram.to_d * grams.to_d).round(3)
      next unless used.positive?
      line.ingredient.consume!(used, kind: "produccion", user: user, note: note_text)
    end
    # 4) The new batch is the stock now.
    out.apply_movement!(grams.to_d, kind: "produccion", user: user, note: note_text)
  end

  def leftover_reason
    "Sobrante de #{output_ingredient&.name} al preparar (Preparación ##{id})"
  end

  def fmt(n)
    n.to_d == n.to_d.round ? n.to_i.to_s : n.to_d.round(1).to_s
  end

  def product_is_batch
    errors.add(:base, "#{product&.name || 'Ese producto'} no se prepara por lote") unless product&.batch_production?
  end

  def bread_is_valid
    group = product && self.class.bread_group(product)
    return unless group
    if bread_choice.nil?
      errors.add(:base, "Elige el pan")
    elsif bread_choice.option_group_id != group.id || !bread_choice.available
      errors.add(:base, "Ese pan no es válido")
    end
  end

  def extras_are_valid
    return if extra_choice_ids.nil? || product.nil?
    allowed = self.class.prep_groups(product).flat_map(&:option_choices).map(&:id)
    errors.add(:base, "Esa verdura no es de este sándwich") if (Array(extra_choice_ids).map(&:to_i) - allowed).any?
  end

  def leftover_destination_chosen
    return unless leftover_grams.to_d.positive?
    case leftover_destination.to_s
    when "keep" then self.leftover_kept = true
    when "merma" then self.leftover_kept = false
    else errors.add(:base, "Elige si lo que sobró se queda o se va a merma")
    end
  end

  def aderezo_has_recipe
    if output_ingredient.nil?
      errors.add(:base, "Elige qué preparaste")
    elsif !self.class.aderezos.exists?(output_ingredient.id)
      errors.add(:base, "#{output_ingredient.name} no es un aderezo para preparar: agrégalo al grupo Aderezo del sándwich en Productos")
    end
  end
end
