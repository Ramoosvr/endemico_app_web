module Catalog
  # Pan dulce → "Pan" muestra solo lo que hay (OptionGroup#only_in_stock).
  # Un pan que llega por primera vez se agrega solo como opción: es un postre
  # por pieza, del mismo proveedor que los panes que ya están en el grupo, y
  # que no se vende con otro botón (Rol, Panqué y Pie tienen el suyo).
  module DailyBread
    module_function

    # Devuelve la opción creada, o nil si este insumo no va en el grupo.
    def offer!(ingredient)
      return unless candidate?(ingredient)

      group = OptionGroup.where(active: true, only_in_stock: true).order(:id)
                         .find { |g| same_supplier?(g, ingredient) }
      return unless group

      group.option_choices.create!(
        name: SellIngredient.display_name(ingredient.name), ingredient: ingredient,
        extra_price: 0, available: true, position: group.option_choices.maximum(:position).to_i + 1
      )
    end

    def candidate?(ingredient)
      !ingredient.archived? && ingredient.unit == "pza" &&
        ingredient.section.to_s.strip.upcase.start_with?("POSTRE") &&
        !RecipeLine.exists?(ingredient_id: ingredient.id) &&
        !OptionChoice.exists?(ingredient_id: ingredient.id) &&
        !OptionChoiceIngredient.exists?(ingredient_id: ingredient.id)
    end

    def same_supplier?(group, ingredient)
      key = SupplierPayment.normalize(ingredient.supplier)
      key.present? && group.option_choices.any? { |c| c.ingredient && SupplierPayment.normalize(c.ingredient.supplier) == key }
    end
  end
end
