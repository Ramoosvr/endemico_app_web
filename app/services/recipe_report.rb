# Everything each active product takes out of the insumos when sold (or,
# for prepared products like the Sandwich, when prepared):
# - recipe lines by size ("todos" = every size);
# - slot lines (Leche, Sabor): the insumo of the option the barista picks;
# - option extras (shot, pump, cup/lid by size) through option_choice_ingredients;
# - products without recipe: the old per-product list, or nothing.
# Used by Insumos → Recetas and `bin/rails recetas:listar`.
class RecipeReport
  Line   = Struct.new(:ingredient, :quantity, :unit, :note, keyword_init: true)
  Option = Struct.new(:group, :choice, :lines, keyword_init: true)
  Entry  = Struct.new(:product, :source, :sizes, :options, keyword_init: true)

  def self.call(products = nil)
    products ||= Product.active.order(:kind, :subkind, :name)
    products.includes(
      { recipe_lines: :ingredient },
      { product_ingredients: :ingredient },
      { option_groups: { option_choices: [ :ingredient, { option_choice_ingredients: :ingredient } ] } }
    ).map { |p| new(p).entry }
  end

  def initialize(product)
    @product = product
  end

  def entry
    recipe = @product.recipe_lines.reject { |l| l.ingredient.nil? || l.ingredient.archived? }
    sizes =
      if recipe.any?
        recipe.group_by { |l| l.size.presence || "todos" }.transform_values do |lines|
          lines.map { |l| recipe_line(l) }
        end
      else
        legacy = @product.product_ingredients.select { |pi| pi.ingredient && !pi.ingredient.archived? && pi.quantity_per_unit.to_d.positive? }
        legacy.any? ? { "todos" => legacy.map { |pi| legacy_line(pi) } } : {}
      end

    source =
      if recipe.any? then "receta"
      elsif sizes.any? then "lista vieja (sin receta de Matriz)"
      else "NO DESCUENTA NADA"
      end

    Entry.new(product: @product, source: source, sizes: sizes, options: options(recipe))
  end

  private

  def recipe_line(l)
    note = l.slot.present? ? "según #{l.slot} elegida; si no se elige: #{l.ingredient.name}" : nil
    Line.new(ingredient: l.slot.present? ? "#{l.slot} (#{l.ingredient.name})" : l.ingredient.name,
             quantity: l.quantity.to_d, unit: l.ingredient.unit, note: note)
  end

  def legacy_line(pi)
    Line.new(ingredient: pi.ingredient.name, quantity: pi.quantity_per_unit.to_d, unit: pi.ingredient.unit,
             note: pi.default_included? ? nil : "solo si lo piden como extra")
  end

  def options(recipe)
    recipe_ids = recipe.map(&:ingredient_id).to_set
    @product.option_groups.flat_map do |group|
      cup_group = Inventory::Deduction::CUP_GROUPS.include?(group.name.to_s.strip.downcase)
      group.option_choices.filter_map do |choice|
        lines = []
        if choice.ingredient && !choice.ingredient.archived?
          lines << Line.new(ingredient: choice.ingredient.name, quantity: nil, unit: choice.ingredient.unit,
                            note: "en lugar del insumo base de #{group.name}")
        end
        choice.option_choice_ingredients.each do |oci|
          ing = oci.ingredient
          next if ing.nil? || ing.archived? || oci.quantity_per_unit.to_d.zero?
          next if cup_group && recipe_ids.include?(ing.id) # ya está en la receta
          lines << Line.new(ingredient: ing.name, quantity: oci.quantity_per_unit.to_d, unit: ing.unit,
                            note: group.counter? ? "por cada uno" : nil)
        end
        Option.new(group: group.name, choice: choice.name, lines: lines) if lines.any?
      end
    end
  end
end
