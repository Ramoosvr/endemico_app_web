module Catalog
  # "Venderlo en Main": turns an insumo that is resold as is (agua de coco,
  # refrescos, panes) into a product in Main whose sale takes 1 pza of it.
  # Reuses the active product with the same name when there is one. The recipe
  # line is marked from_pos so "Actualizar recetas" (Matriz) does not remove it.
  module SellIngredient
    SECTIONS = {
      "refrescos" => [ "bebida", "refrescos", "Bebidas · Refrescos" ],
      "frios"     => [ "bebida", "frios",     "Bebidas · Fríos" ],
      "otro"      => [ "bebida", "otro",      "Bebidas · Otro" ],
      "comida"    => [ "comida", "otro",      "Comida" ],
      "postre"    => [ "postre", "otro",      "Postres" ]
    }.freeze

    module_function

    def call(ingredient, price:, section:, name: nil)
      amount = price.to_s.strip.delete("$,").presence&.then { |s| BigDecimal(s) rescue nil }
      raise ArgumentError, "pon el precio de venta para Main" unless amount&.positive?
      kind, subkind, = SECTIONS.fetch(section.to_s) { raise ArgumentError, "elige en qué sección de Main va" }

      title = (name.to_s.strip.presence || ingredient.name.to_s.strip)
      title = title[0].upcase + title[1..].to_s

      Product.transaction do
        product = Product.active.find_by("LOWER(TRIM(name)) = ?", title.downcase) || Product.new(name: title, stock: 999)
        product.assign_attributes(kind: kind, subkind: subkind, price: amount, active: true, featured: true)
        product.cost = ingredient.effective_unit_cost.round(2) if product.recipe_lines.empty? && product.fixed_cost.nil?
        product.save!
        unless product.recipe_lines.exists?(ingredient_id: ingredient.id)
          product.recipe_lines.create!(ingredient: ingredient, quantity: 1, from_pos: true)
        end
        product
      end
    end

    # Products that are this insumo resold as is (a 1-line recipe of it).
    def products_for(ingredient)
      ids = RecipeLine.where(ingredient_id: ingredient.id).pluck(:product_id)
      Product.active.where(id: ids).select { |p| p.recipe_lines.size == 1 }
    end
  end
end
