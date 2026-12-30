# Diego (30/12): "Té caliente" (12 oz $55 / 16 oz $65) y "Té helado" (16 oz $65)
# en Tés y tisanas, junto a las tisanas. Mismo precio en todos los sabores.
# - Tés sueltos (Negro Assam, Verde Temple of Heaven y Almendras a la canela):
#   3 g en todos los tamaños.
# - Tés de sobre (los demás): se cobran desde hoy, pero todavía no descuentan
#   su sobre. Ya están en Matriz (TES-31 a TES-35) sin precio ni tienda.
# El té cuelga de la opción de Sabor (no de una línea "Sabor" de la receta):
# así un sabor sin insumo no descuenta el té de otro.
# Sin leche: té, agua y endulzante. Las recetas también están en Matriz.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddHotAndIcedTea < ActiveRecord::Migration[8.1]
  STOCK = 999 # contador de bebidas; 0 = "Agotado"
  LOOSE_GRAMS = 3

  # [sabor, insumo suelto (COD) o nil si es de sobre]
  FLAVORS = [
    [ "Negro (Assam)",            "TES-22" ],
    [ "Verde (Temple of Heaven)", "TES-21" ],
    [ "Almendras a la canela",    "TES-20" ],
    [ "Limón (sobre)", nil ],
    [ "Limón con jengibre (sobre)", nil ],
    [ "Manzana canela (sobre)", nil ],
    [ "Verde (sobre)", nil ],
    [ "Negro (sobre)", nil ]
  ].freeze

  # Cada sobre descuenta 1 g, igual que en las demás bebidas.
  SWEETENERS = [ [ "Sin endulzante", nil ], [ "Azúcar", "END-01" ], [ "Splenda", "END-03" ],
                 [ "Stevia", "END-04" ], [ "Mascabado", "END-02" ] ].freeze

  # sizes: [tamaño, precio extra, costo (Costo Total de la tarjeta)]
  # recipe: [insumo (COD), cantidad, tamaño]
  PRODUCTS = [
    { name: "Té caliente", price: 55, cost: 12.39,
      sizes: [ [ "12 oz", 0, 12.39 ], [ "16 oz", 10, 12.82 ] ],
      recipe: [ [ "DES-04", 1, "12 oz" ], [ "DES-05", 1, "12 oz" ], [ "COM-03", 1, "12 oz" ],
                [ "DES-06", 1, "16 oz" ], [ "DES-05", 1, "16 oz" ], [ "COM-03", 1, "16 oz" ] ] },
    { name: "Té helado", price: 65, cost: 15.32, sizes: nil,
      recipe: [ [ "AGU-03", 200 ], [ "DES-07", 1 ], [ "DES-09", 1 ], [ "DES-08", 1 ] ] }
  ].freeze

  def up
    PRODUCTS.each { |spec| add(spec) }
  end

  # Nunca se borra: si ya se vendió, sus ventas siguen intactas.
  def down
    PRODUCTS.each { |spec| Product.where(name: spec[:name]).update_all(active: false) }
  end

  private

  def add(spec)
    if (old = Product.find_by(name: spec[:name]))
      old.update!(active: true)
      return say("#{spec[:name]} ya existe")
    end

    product = Product.create!(name: spec[:name], kind: "bebida", subkind: "tes", price: spec[:price],
                              cost: spec[:cost], fixed_cost: spec[:cost], stock: STOCK, featured: true, active: true)
    if spec[:sizes]
      sizes = group(product, "Tamaño", 0, spec[:sizes].map { |name, extra, _| [ name, extra ] }, preselect: true)
      spec[:sizes].each_with_index { |(_, _, cost), i| sizes[i].update!(fixed_cost: cost) }
    end
    flavors = group(product, "Sabor", 10, FLAVORS.map { |name, _| [ name, 0 ] }, preselect: false)
    link(flavors, FLAVORS, LOOSE_GRAMS)
    sweeteners = group(product, "Endulzante", 30, SWEETENERS.map { |name, _| [ name, 0 ] }, preselect: true)
    link(sweeteners, SWEETENERS, 1)
    recipe(product, spec[:recipe])
  end

  def recipe(product, lines)
    lines.each_with_index do |(cod, quantity, size), i|
      ingredient = insumo(cod)
      next say("#{product.name}: no existe #{cod} en el POS, se salta esa línea de la receta") unless ingredient
      RecipeLine.create!(product: product, ingredient: ingredient, quantity: quantity, size: size, position: i)
    end
  end

  # Lo que descuenta cada opción al elegirla.
  def link(choices, list, quantity)
    list.each_with_index do |(name, cod), i|
      next unless cod
      ingredient = insumo(cod)
      next say("#{name}: no existe #{cod} en el POS, se cobra sin descontar") unless ingredient
      OptionChoiceIngredient.create!(option_choice: choices[i], ingredient: ingredient, quantity_per_unit: quantity)
    end
  end

  def group(product, name, position, choices, preselect:)
    group = OptionGroup.create!(product: product, name: name, required: true, selection_mode: "single",
                                position: position, preselect_first: preselect, active: true)
    choices.each_with_index.map do |(choice, extra), i|
      OptionChoice.create!(option_group: group, name: choice, extra_price: extra, position: i,
                           default_selected: preselect && i.zero?, available: true, active: true)
    end
  end

  def insumo(cod) = Ingredient.active.find_by(external_id: cod)
end
