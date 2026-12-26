# Diego (26/12): sección nueva "Especiales", debajo de Fríos, con un solo botón:
# "Chocolate caliente Abuelita", 12 oz $95 / 16 oz $110. Tarjetas de Matriz
# "Chocolate Caliente 12oz" y "Chocolate Caliente 16oz": 20 g de Chocolate
# Abuelita (POL-15), leche 210/260 ml, vaso y tapa del tamaño, manga.
# Pide tamaño, leche (sin preselección, como todas) y endulzante.
# La receta se carga aquí para que descuente desde la primera venta;
# "Actualizar recetas" la reescribe igual.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddEspecialesChocolateAbuelita < ActiveRecord::Migration[8.1]
  NAME = "Chocolate caliente Abuelita".freeze
  STOCK = 999 # contador de bebidas; 0 = "Agotado"

  # [opción, precio extra, costo (Costo Total de la tarjeta)]
  SIZES = [ [ "12 oz", 0, 18.21 ], [ "16 oz", 15, 19.56 ] ].freeze
  MILKS = [
    [ "Entera", 0, "LEC-01" ], [ "Deslactosada light", 0, "LEC-02" ], [ "Almendra", 10, "LEC-04" ],
    [ "Coco", 10, "ALI-37" ], [ "Avena", 10, "LEC-03" ], [ "Soya", 10, "LEC-05" ]
  ].freeze
  # Cada sobre descuenta 1 g, igual que en las demás bebidas.
  SWEETENERS = [ [ "Sin endulzante", nil ], [ "Azúcar", "END-01" ], [ "Splenda", "END-03" ],
                 [ "Stevia", "END-04" ], [ "Mascabado", "END-02" ] ].freeze

  # [insumo (COD), cantidad, grupo que lo reemplaza, tamaño]
  RECIPE = [
    [ "POL-15", 20, nil, "12 oz" ], [ "LEC-01", 210, "Leche", "12 oz" ],
    [ "DES-04", 1, nil, "12 oz" ], [ "DES-05", 1, nil, "12 oz" ], [ "COM-03", 1, nil, "12 oz" ],
    [ "POL-15", 20, nil, "16 oz" ], [ "LEC-01", 260, "Leche", "16 oz" ],
    [ "DES-06", 1, nil, "16 oz" ], [ "DES-05", 1, nil, "16 oz" ], [ "COM-03", 1, nil, "16 oz" ]
  ].freeze

  def up
    if (old = Product.find_by("LOWER(TRIM(name)) = ?", NAME.downcase))
      old.update!(active: true)
      return say("#{NAME} ya existe")
    end

    product = Product.create!(name: NAME, kind: "bebida", subkind: "especiales", price: 95,
                              cost: SIZES[0][2], fixed_cost: SIZES[0][2], stock: STOCK, featured: true, active: true)

    sizes = group(product, "Tamaño", 0, preselect: true)
    SIZES.each_with_index do |(name, extra, cost), i|
      choice(sizes, name, i, extra: extra, fixed_cost: cost, default_selected: i.zero?)
    end

    milks = group(product, "Leche", 20, preselect: false)
    MILKS.each_with_index { |(name, extra, cod), i| choice(milks, name, i, extra: extra, ingredient: insumo(cod)) }

    sweeteners = group(product, "Endulzante", 30, preselect: true)
    SWEETENERS.each_with_index do |(name, cod), i|
      picked = choice(sweeteners, name, i, default_selected: i.zero?)
      sachet = cod && insumo(cod)
      OptionChoiceIngredient.create!(option_choice: picked, ingredient: sachet, quantity_per_unit: 1) if sachet
    end

    RECIPE.each_with_index do |(cod, quantity, slot, size), i|
      ingredient = insumo(cod)
      next say("#{NAME}: no existe #{cod} en el POS, se salta esa línea de la receta") unless ingredient
      RecipeLine.create!(product: product, ingredient: ingredient, quantity: quantity, slot: slot, size: size, position: i)
    end
  end

  # Nunca se borra: si ya se vendió, sus ventas siguen intactas.
  def down
    Product.where("LOWER(TRIM(name)) = ?", NAME.downcase).update_all(active: false)
  end

  private

  def insumo(cod) = Ingredient.active.find_by(external_id: cod)

  def group(product, name, position, preselect:)
    OptionGroup.create!(product: product, name: name, required: true, selection_mode: "single",
                        position: position, preselect_first: preselect, active: true)
  end

  def choice(group, name, position, extra: 0, ingredient: nil, fixed_cost: nil, default_selected: false)
    OptionChoice.create!(option_group: group, name: name, extra_price: extra, position: position, ingredient_id: ingredient&.id,
                         fixed_cost: fixed_cost, default_selected: default_selected, available: true, active: true)
  end
end
