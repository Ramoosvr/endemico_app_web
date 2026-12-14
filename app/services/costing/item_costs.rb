module Costing
  # Cost of each sold order item, priced with the Matriz unit prices.
  #
  # - "venta":  the item has its inventory movements from a Matriz recipe
  #             (coffee, milk, cup, protein, extra aderezo…). Each movement
  #             keeps the unit cost of that day; older ones use today's cost.
  # - "receta": no usable movements (sold before Matriz was connected, before
  #             the product had its recipe, or the deduction failed): today's
  #             Matriz recipe for the same options. Old products that were
  #             replaced ("Latte 12 oz" → "Latte" with size 12 oz) use the
  #             recipe of the product that replaced them.
  # - "sin_receta": no recipe in Matriz for it, even today.
  class ItemCosts
    Result = Struct.new(:cost, :source, keyword_init: true)
    Pick = Struct.new(:option_group_name, :choice_name, :option_choice, :quantity, keyword_init: true)
    Item = Struct.new(:product, :quantity, :chosen_options, :removed_ingredients, :extras, keyword_init: true)

    SIZE_GROUP = Inventory::Deduction::SIZE_GROUP
    PREPARED_STATUSES = %w[produccion preparado].freeze
    # Old POS names → the product that replaced them (before the size suffix).
    ALIASES = {
      "capuccino" => "cappuccino",
      "chai vainilla" => "chai latte",
      "chai latte vainilla" => "chai latte",
      "chai helado vainilla" => "iced chai"
    }.freeze

    attr_reader :zero_cost_ingredients

    def self.for(items)
      new(items).call
    end

    def initialize(items)
      @items = items.to_a
      @zero_cost_ingredients = Set.new
      @successors = {}
    end

    def call
      movements = InventoryMovement.where(order_item_id: @items.map(&:id), kind: "venta")
                                   .includes(:ingredient).group_by(&:order_item_id)
      @items.to_h { |item| [ item.id, cost_for(item, movements[item.id]) ] }
    end

    private

    def cost_for(item, movements)
      # Movements count only when they came from a Matriz recipe; "sin_receta"
      # ones came from the old per-product list of the first POS.
      # Prepared sandwiches: the sale only moved the aderezo, the rest went out
      # when they were prepared, so they are priced by the full recipe.
      prepared = item.inventory_status.in?(PREPARED_STATUSES)
      if movements.present? && item.inventory_status != "sin_receta" && !prepared
        cost = movements.sum(0.to_d) do |m|
          # Un costo guardado en 0 (el insumo aún no tenía precio en Matriz)
          # usa el costo de hoy, para no contar esa venta como gratis.
          unit = m.unit_cost.to_d.positive? ? m.unit_cost : m.ingredient.effective_unit_cost
          note_zero(m.ingredient, unit)
          -m.quantity.to_d * unit.to_d
        end
        return Result.new(cost: cost, source: "venta")
      end

      amounts = recipe_amounts(item)
      return Result.new(cost: 0.to_d, source: "sin_receta") if amounts.blank?

      cost = amounts.sum(0.to_d) do |ing, amount|
        note_zero(ing, ing.effective_unit_cost)
        amount.to_d * ing.effective_unit_cost
      end
      Result.new(cost: cost, source: "receta")
    rescue StandardError => e
      Rails.logger.error("[ganancias] item #{item.id}: #{e.class}: #{e.message}")
      Result.new(cost: 0.to_d, source: "sin_receta")
    end

    # Today's recipe for this item, or for the product that replaced it.
    # Sales from before a product had sizes carry no size: they take the size
    # whose price matches what was charged, or the default one.
    def recipe_amounts(item)
      product, size = item.product.recipe_lines.any? ? [ item.product, nil ] : successor(item.product)
      return nil unless product

      picks = item.chosen_options.to_a
      group = product.option_groups.find(&:size?)
      has_size = picks.any? { |c| c.option_group_name.to_s.strip.casecmp?(SIZE_GROUP) }
      if group && (size || !has_size)
        picks = picks.reject { |c| c.option_group_name.to_s.strip.casecmp?(SIZE_GROUP) }
        choice = size_choice(group, size, item)
        picks += [ Pick.new(option_group_name: group.name, choice_name: choice&.name, option_choice: choice, quantity: 1) ] if choice
      end
      proxy = Item.new(product: product, quantity: item.quantity, chosen_options: picks,
                       removed_ingredients: item.removed_ingredients, extras: item.extras)
      Inventory::Deduction.for(proxy).amounts
    end

    def size_choice(group, size, item)
      choices = group.option_choices.to_a
      return choices.find { |c| c.name.to_s.strip.casecmp?(size) } if size
      paid = item.unit_price.to_d
      choices.find { |c| (group.product.price.to_d + c.extra_price.to_d) == paid } || group.preselected_choice
    end

    # "Latte 12 oz" → [Latte, "12 oz"]; "Capuccino 12 oz" → [Cappuccino, "12 oz"].
    def successor(product)
      key = product.id
      return @successors[key] if @successors.key?(key)

      name = product.name.to_s.strip.downcase
      size = nil
      if (m = name.match(/\A(.+?)\s+(\d+)\s*oz\z/))
        name = m[1]
        size = "#{m[2]} oz"
      end
      name = ALIASES.fetch(name, name)
      target = Product.joins(:recipe_lines).where.not(id: product.id)
                      .where("LOWER(TRIM(products.name)) = ?", name)
                      .order(active: :desc, id: :desc).first
      target ||= Product.joins(:recipe_lines).where.not(id: product.id)
                        .where("LOWER(TRIM(products.name)) = ?", product.name.to_s.strip.downcase)
                        .order(active: :desc, id: :desc).first
      @successors[key] = target ? [ target, (size if target.option_groups.any?(&:size?)) ] : nil
    end

    def note_zero(ingredient, unit)
      @zero_cost_ingredients << ingredient.name if ingredient && unit.to_d.zero?
    end
  end
end
