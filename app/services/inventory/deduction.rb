module Inventory
  # Works out which ingredients one order item consumes:
  # - the product's recipe lines for the chosen size, with "slot" lines
  #   (Leche, Sabor) taking the ingredient of the option the barista picked;
  # - option extras (shot, pump, flavor) through option_choice_ingredients;
  # - legacy product ingredients (removable / paid extras).
  # Archived ingredients (the old POS catalog) are ignored.
  class Deduction
    SIZE_GROUP = "tamaño".freeze
    # Groups whose ingredients are the cup/lid/sleeve, already in the recipe.
    CUP_GROUPS = [ SIZE_GROUP, "temperatura" ].freeze

    Result = Struct.new(:amounts, :status, keyword_init: true)

    def self.for(item)
      new(item).call
    end

    def initialize(item)
      @item = item
    end

    def call
      qty = @item.quantity.to_i
      amounts = Hash.new { |h, k| h[k] = 0.to_d }
      return Result.new(amounts: {}, status: "ok") if qty <= 0

      product = @item.product
      chosen  = @item.chosen_options.to_a
      size    = chosen.find { |c| c.option_group_name.to_s.strip.downcase == SIZE_GROUP }&.choice_name
      has_recipe = product.recipe_lines.any?
      recipe_ids = Set.new

      product.recipe_lines.each do |line|
        next unless line.applies_to_size?(size)
        recipe_ids << line.ingredient_id
        # A slot in an "elegir varias" group (Sandwich "Aderezo") can have
        # several picks: each one deducts the line quantity of its own insumo.
        slot_ingredients(line, chosen).each do |ing|
          next if ing.nil? || ing.archived?
          amounts[ing] += line.quantity.to_d * qty
        end
      end

      chosen.each do |cop|
        choice = cop.option_choice
        next unless choice
        cup_group = CUP_GROUPS.include?(cop.option_group_name.to_s.strip.downcase)
        choice.option_choice_ingredients.each do |oci|
          ing = oci.ingredient
          next if ing.nil? || ing.archived? || oci.quantity_per_unit.to_d.zero?
          # Cup, lid and sleeve hang from the Size/Temperature options too;
          # when the recipe already has that ingredient, don't count it twice.
          next if cup_group && recipe_ids.include?(oci.ingredient_id)
          amounts[ing] += oci.quantity_per_unit.to_d * qty * [ cop.quantity.to_i, 1 ].max
        end
      end

      # Products with a recipe use only the recipe and option extras; the old
      # per-product ingredient list is kept for products without one.
      return Result.new(amounts: amounts.to_h, status: "ok") if has_recipe

      removed_ids = @item.removed_ingredients.map(&:ingredient_id).to_set
      extra_ids   = @item.extras.map(&:ingredient_id).to_set
      product.product_ingredients.each do |pi|
        ing = pi.ingredient
        next if ing.nil? || ing.archived? || pi.quantity_per_unit.to_d.zero?
        included = pi.default_included? ? !removed_ids.include?(pi.ingredient_id) : extra_ids.include?(pi.ingredient_id)
        amounts[ing] += pi.quantity_per_unit.to_d * qty if included
      end

      Result.new(amounts: amounts.to_h, status: "sin_receta")
    end

    private

    # The insumo of each pick in the line's slot; a pick with no insumo mapped
    # (or no pick at all) uses the recipe line's own insumo.
    def slot_ingredients(line, chosen)
      return [ line.ingredient ] if line.slot.blank?
      picks = chosen.select { |c| c.option_group_name.to_s.strip.casecmp?(line.slot.to_s.strip) }
      return [ line.ingredient ] if picks.empty?
      picks.map { |c| c.option_choice&.ingredient || line.ingredient }
    end
  end
end
