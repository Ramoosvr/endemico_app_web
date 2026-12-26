# Diego (26/12): 7 bebidas frías de 16 oz en "Especiales", con la receta de sus
# tarjetas de Matriz (Recetario › ESPECIALES).
# - Las que llevan leche dejan elegirla (vegetales +$10, sin preselección). La
#   Pink matcha siempre lleva leche de coco, ya incluida en el precio.
# - Las de espresso usan 20 g de café, normal o descafeinado.
# - Sunset y Orange descuentan la Topo Chico y la lata de tónica completas.
# - Vaso curvo, tapa boquilla y popote; el endulzante es opcional.
# Los insumos ALI-45 a ALI-50 llegan de Matriz antes que esta migración.
# La receta se carga aquí para que descuente desde la primera venta;
# "Actualizar recetas" la reescribe igual.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddColdEspeciales < ActiveRecord::Migration[8.1]
  STOCK = 999 # contador de bebidas; 0 = "Agotado"

  COFFEES = [ [ "Normal", 0, "CAF-01" ], [ "Descafeinado", 0, "CAF-02" ] ].freeze
  MILKS = [
    [ "Entera", 0, "LEC-01" ], [ "Deslactosada light", 0, "LEC-02" ], [ "Almendra", 10, "LEC-04" ],
    [ "Coco", 10, "ALI-37" ], [ "Avena", 10, "LEC-03" ], [ "Soya", 10, "LEC-05" ]
  ].freeze
  # Cada sobre descuenta 1 g, igual que en las demás bebidas.
  SWEETENERS = [ [ "Sin endulzante", nil ], [ "Azúcar", "END-01" ], [ "Splenda", "END-03" ],
                 [ "Stevia", "END-04" ], [ "Mascabado", "END-02" ] ].freeze

  COFFEE = [ "CAF-01", 20, "Café" ].freeze
  MILK = [ "LEC-01", 200, "Leche" ].freeze
  CUP = [ [ "DES-07", 1 ], [ "DES-09", 1 ], [ "DES-08", 1 ] ].freeze

  # cost = "Costo Total" de la tarjeta; recipe = [insumo (COD), cantidad, grupo que lo reemplaza]
  DRINKS = [
    { name: "Pink matcha", price: 145, cost: 48.50,
      recipe: [ [ "POL-01", 3 ], [ "ALI-45", 30 ], [ "ALI-37", 200 ], [ "JAR-01", 15 ], [ "AGU-03", 180 ] ] },
    { name: "Matcha mango", price: 135, cost: 37.97,
      recipe: [ [ "POL-01", 3 ], [ "ALI-46", 30 ], MILK, [ "AGU-03", 200 ] ] },
    { name: "White velvet", price: 115, cost: 27.61,
      recipe: [ COFFEE, [ "POL-09", 30 ], MILK, [ "AGU-03", 200 ] ] },
    { name: "Coco noir", price: 115, cost: 26.87,
      recipe: [ COFFEE, [ "POL-10", 20 ], [ "TES-08", 15 ], MILK, [ "AGU-03", 180 ], [ "ALI-48", 5 ] ] },
    { name: "Golden latte", price: 125, cost: 25.24,
      recipe: [ COFFEE, [ "ALI-47", 30 ], [ "JAR-01", 15 ], MILK, [ "AGU-03", 200 ], [ "ALI-38", 1 ] ] },
    { name: "Sunset espresso", price: 115, cost: 29.16,
      recipe: [ COFFEE, [ "ALI-49", 30 ], [ "EMB-06", 1 ], [ "TES-09", 15 ], [ "AGU-03", 180 ], [ "ALI-50", 0.125 ] ] },
    { name: "Orange espresso", price: 115, cost: 37.46,
      recipe: [ COFFEE, [ "ALI-49", 150 ], [ "AGU-02", 1 ], [ "AGU-03", 180 ] ] }
  ].freeze

  def up
    DRINKS.each do |drink|
      if (old = Product.find_by("LOWER(TRIM(name)) = ?", drink[:name].downcase))
        old.update!(active: true)
        say("#{drink[:name]} ya existe")
        next
      end
      add(drink)
    end
  end

  # Nunca se borran: si ya se vendieron, sus ventas siguen intactas.
  def down
    Product.where("LOWER(TRIM(name)) IN (?)", DRINKS.map { |d| d[:name].downcase }).update_all(active: false)
  end

  private

  def add(drink)
    product = Product.create!(name: drink[:name], kind: "bebida", subkind: "especiales", price: drink[:price],
                              cost: drink[:cost], fixed_cost: drink[:cost], stock: STOCK, featured: true, active: true)
    recipe = drink[:recipe] + CUP
    slots = recipe.filter_map { |line| line[2] }
    group(product, "Café", 10, COFFEES, preselect: true) if slots.include?("Café")
    group(product, "Leche", 20, MILKS, preselect: false) if slots.include?("Leche")
    sweeteners(product)

    recipe.each_with_index do |(cod, quantity, slot), i|
      ingredient = insumo(cod)
      next say("#{drink[:name]}: no existe #{cod} en el POS, se salta esa línea de la receta") unless ingredient
      RecipeLine.create!(product: product, ingredient: ingredient, quantity: quantity, slot: slot, position: i)
    end
  end

  def sweeteners(product)
    choices = group(product, "Endulzante", 30, SWEETENERS.map { |name, _| [ name, 0, nil ] }, preselect: true)
    SWEETENERS.each_with_index do |(_, cod), i|
      sachet = cod && insumo(cod)
      OptionChoiceIngredient.create!(option_choice: choices[i], ingredient: sachet, quantity_per_unit: 1) if sachet
    end
  end

  def group(product, name, position, choices, preselect:)
    group = OptionGroup.create!(product: product, name: name, required: true, selection_mode: "single",
                                position: position, preselect_first: preselect, active: true)
    choices.each_with_index.map do |(choice, extra, cod), i|
      OptionChoice.create!(option_group: group, name: choice, extra_price: extra, position: i,
                           ingredient_id: cod && insumo(cod)&.id, default_selected: preselect && i.zero?,
                           available: true, active: true)
    end
  end

  def insumo(cod) = Ingredient.active.find_by(external_id: cod)
end
