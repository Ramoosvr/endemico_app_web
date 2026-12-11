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

      title = display_name(name.to_s.strip.presence || ingredient.name)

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

    # Products that are this insumo resold as is (a 1-line recipe of it). A
    # line with a slot (Pan dulce: "Pan" → the chosen bread) doesn't count.
    def products_for(ingredient, scope: Product.active)
      ids = RecipeLine.where(ingredient_id: ingredient.id, slot: [ nil, "" ]).pluck(:product_id)
      scope.where(id: ids).select { |p| p.recipe_lines.size == 1 }
    end

    # The insumo changed in Stock (or from Matriz): its product in Main follows.
    # - Renamed: the product takes the new name. Its recipe line is marked
    #   from_pos so a Matriz sheet still listing the old name doesn't strip it.
    # - Archived: the product leaves Main. Unarchived: it comes back.
    def sync_from(ingredient, renamed:, archive_changed:)
      if archive_changed
        if ingredient.archived?
          products_for(ingredient).each { |p| p.update!(active: false) }
        else
          products_for(ingredient, scope: Product.where(active: false)).each { |p| p.update!(active: true) }
        end
      end
      return unless renamed && !ingredient.archived?

      title = display_name(ingredient.name)
      products_for(ingredient).each do |p|
        next if p.name == title
        next if Product.active.where.not(id: p.id).exists?([ "LOWER(TRIM(name)) = ?", title.downcase ])
        p.update!(name: title)
        p.recipe_lines.update_all(from_pos: true)
      end
    end

    # "PAN DULCE" -> "Pan dulce"; "agua de coco" -> "Agua de coco".
    def display_name(raw)
      s = raw.to_s.strip.squeeze(" ")
      s = s.downcase if s.match?(/\p{L}/) && s == s.upcase
      s.empty? ? s : s[0].upcase + s[1..]
    end
  end
end
