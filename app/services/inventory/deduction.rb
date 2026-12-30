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

    # only_slots / skip_slots: limit the recipe lines by their slot (a
    # prepared Sandwich deducts everything but "Aderezo" when it is prepared,
    # and only "Aderezo" when it is sold). options: false leaves out the
    # option extras (the bread was used when it was prepared).
    def self.for(item, only_slots: nil, skip_slots: nil, options: true)
      new(item, only_slots: only_slots, skip_slots: skip_slots, options: options).call
    end

    def initialize(item, only_slots: nil, skip_slots: nil, options: true)
      @item = item
      @only_slots = only_slots&.map { |s| s.to_s.strip.downcase }
      @skip_slots = Array(skip_slots).map { |s| s.to_s.strip.downcase }
      @options = options
    end

    def call
      qty = @item.quantity.to_i
      amounts = Hash.new { |h, k| h[k] = 0.to_d }
      return Result.new(amounts: {}, status: "ok") if qty <= 0

      product = @item.product
      chosen  = @item.chosen_options.to_a
      size    = self.class.recipe_size(product, chosen)
      has_recipe = product.recipe_lines.any?
      recipe_ids = Set.new
      # Sandwich "Verduras" (elegir varias): Lechuga → Lechuga italiana. A plain
      # recipe line of an insumo offered there only counts when it was picked.
      optional_ids = self.class.optional_ingredient_ids(product)
      picked_ids = chosen.filter_map { |c| c.option_choice&.ingredient_id }.to_set

      product.recipe_lines.each do |line|
        next unless line.size.blank? || line.size == size
        recipe_ids << line.ingredient_id
        slot = line.slot.to_s.strip.downcase
        next if @only_slots && !@only_slots.include?(slot)
        next if @skip_slots.include?(slot)
        next if slot.empty? && optional_ids.include?(line.ingredient_id) && !picked_ids.include?(line.ingredient_id)
        # A slot in an "elegir varias" group (Sandwich "Aderezo") can have
        # several picks: each one deducts the line quantity of its own insumo.
        slot_ingredients(line, chosen).each do |ing|
          next if ing.nil? || ing.archived?
          amounts[ing] += line.quantity.to_d * qty
        end
      end

      chosen.each do |cop|
        break unless @options
        choice = cop.option_choice
        next unless choice
        cup_group = self.class.size_group?(cop.option_group_name) || self.class.norm(cop.option_group_name) == "temperatura"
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

    # Insumos that are a choice of an "elegir varias" group that is not a recipe
    # slot (Sandwich · Verduras), so the recipe line only counts when picked.
    def self.optional_ingredient_ids(product)
      slots = product.recipe_lines.map { |l| l.slot.to_s.strip.downcase }.reject(&:empty?)
      product.option_groups.select { |g| g.multiple? && !slots.include?(g.name.to_s.strip.downcase) }
             .flat_map(&:option_choices).filter_map(&:ingredient_id).to_set
    end

    # "Tamaño", "tamano", "TAMAÑO " -> "tamano"; "12 oz", "12oz", "12 OZ" -> "12oz".
    def self.norm(text)
      text.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "").downcase.gsub(/\s+/, "")
    end

    def self.size_group?(name)
      norm(name) == "tamano"
    end

    # The recipe size this sale uses, spelled as in the recipe lines. Matches
    # the size the barista picked ignoring accents, spaces and case; when
    # nothing matches (no size picked, or a different spelling) it falls back
    # to the size preselected in the POS, then to the smallest one, so a sale
    # never skips the cup, lid and coffee.
    def self.recipe_size(product, chosen)
      sizes = product.recipe_lines.map(&:size).compact_blank.uniq
      return nil if sizes.empty?

      picked = norm(chosen.find { |c| size_group?(c.option_group_name) }&.choice_name)
      if picked.present?
        match = sizes.find { |s| norm(s) == picked } ||
                sizes.find { |s| picked.include?(norm(s)) || norm(s).include?(picked) }
        return match if match
      end

      group = product.option_groups.find { |g| size_group?(g.name) }
      default = norm(group&.preselected_choice&.name)
      sizes.find { |s| default.present? && norm(s) == default } ||
        sizes.min_by { |s| [ s.to_s[/\d+/].to_i, s.to_s ] }
    end

    private

    # The insumo of each pick in the line's slot; a pick with no insumo mapped
    # (or no pick at all) uses the recipe line's own insumo. A pick that brings
    # its own amounts instead (Té: "Limón (sobre)" → 1 sobre, while the loose
    # teas use the grams of the line) takes nothing from the line.
    def slot_ingredients(line, chosen)
      return [ line.ingredient ] if line.slot.blank?
      picks = chosen.select { |c| c.option_group_name.to_s.strip.casecmp?(line.slot.to_s.strip) }
      return [ line.ingredient ] if picks.empty?
      picks.reject { |c| own_amounts?(c.option_choice) }.map { |c| c.option_choice&.ingredient || line.ingredient }
    end

    def own_amounts?(choice)
      choice && choice.ingredient.nil? &&
        choice.option_choice_ingredients.any? { |oci| oci.ingredient && !oci.ingredient.archived? && oci.quantity_per_unit.to_d.positive? }
    end
  end
end
