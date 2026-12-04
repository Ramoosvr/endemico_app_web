module Costing
  # What one piece of a product costs by its Matriz recipe, with the options
  # the pop-up starts with (default size, default milk…). This is what the
  # "Costo" of a product shows; it is refreshed after every Matriz sync.
  class RecipeCost
    Pick = Struct.new(:option_group_name, :choice_name, :option_choice, :quantity, keyword_init: true)
    Item = Struct.new(:product, :quantity, :chosen_options, :removed_ingredients, :extras, keyword_init: true)

    def self.for(product)
      new(product).call
    end

    # A product with a fixed cost (the card's "Costo Total" in Matriz, or one
    # set by hand) keeps it. Other products with a recipe get it from the
    # recipe; the rest keep the cost typed in Productos. Returns how many
    # changed.
    def self.refresh_all!
      changed = 0
      Product.includes(recipe_lines: :ingredient,
                       option_groups: { option_choices: [ :ingredient, { option_choice_ingredients: :ingredient } ] })
             .find_each do |product|
        if product.fixed_cost.present?
          next if product.cost.to_d == product.fixed_cost.to_d
          product.update_column(:cost, product.fixed_cost)
          changed += 1
          next
        end
        next if product.recipe_lines.empty?
        cost = self.for(product).round(2)
        next if cost == product.cost.to_d
        product.update_column(:cost, cost)
        changed += 1
      end
      changed
    end

    def initialize(product)
      @product = product
    end

    def call
      amounts.sum(0.to_d) { |ing, amount| amount.to_d * ing.effective_unit_cost }
    end

    # What one piece uses of each ingredient, with the default options.
    def amounts
      item = Item.new(product: @product, quantity: 1, chosen_options: default_picks,
                      removed_ingredients: [], extras: [])
      Inventory::Deduction.for(item).amounts
    end

    private

    def default_picks
      @product.option_groups.flat_map do |group|
        choices =
          if group.single? then [ group.preselected_choice ].compact
          elsif group.multiple? then group.option_choices.select { |c| c.default_selected && c.available }
          else [] # counters are paid extras, not part of the base drink
          end
        choices.map { |c| Pick.new(option_group_name: group.name, choice_name: c.name, option_choice: c, quantity: 1) }
      end
    end
  end
end
