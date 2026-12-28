# Diego (28/12): "Spanish latte" en Especiales, un solo botón que pide elegir
# caliente o frío (sin preselección): Caliente 12 oz $105, Caliente 16 oz $115
# y Frío 16 oz $115, con la receta de sus tarjetas de Matriz (Recetario › ESPECIALES).
# - 20 g de café, normal o descafeinado, como las demás de espresso.
# - Se elige la leche (vegetales +$10, sin preselección); el endulzante es opcional.
# La leche condensada (LEC-14) llega de Matriz antes que esta migración, en 0 y
# sin precio: Diego dejó pendiente la compra, así que el costo aún no la incluye.
# La receta se carga aquí para que descuente desde la primera venta;
# "Actualizar recetas" la reescribe igual.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddSpanishLatte < ActiveRecord::Migration[8.1]
  NAME = "Spanish latte".freeze
  STOCK = 999 # contador de bebidas; 0 = "Agotado"
  CONDENSED = "LEC-14".freeze # Leche condensada

  COFFEES = [ [ "Normal", 0, "CAF-01" ], [ "Descafeinado", 0, "CAF-02" ] ].freeze
  MILKS = [
    [ "Entera", 0, "LEC-01" ], [ "Deslactosada light", 0, "LEC-02" ], [ "Almendra", 10, "LEC-04" ],
    [ "Coco", 10, "ALI-37" ], [ "Avena", 10, "LEC-03" ], [ "Soya", 10, "LEC-05" ]
  ].freeze
  # Cada sobre descuenta 1 g, igual que en las demás bebidas.
  SWEETENERS = [ [ "Sin endulzante", nil ], [ "Azúcar", "END-01" ], [ "Splenda", "END-03" ],
                 [ "Stevia", "END-04" ], [ "Mascabado", "END-02" ] ].freeze

  # [opción, precio extra, costo (Costo Total de la tarjeta)]
  SIZES = [ [ "Caliente 12 oz", 0, 18.96 ], [ "Caliente 16 oz", 10, 20.54 ], [ "Frío 16 oz", 10, 18.89 ] ].freeze
  COST = SIZES.map(&:last).min # el mismo que deja "Actualizar recetas"

  # opción => [insumo (COD), cantidad, grupo que lo reemplaza]
  RECIPE = {
    "Caliente 12 oz" => [ [ "CAF-01", 20, "Café" ], [ CONDENSED, 30 ], [ "LEC-01", 200, "Leche" ],
                          [ "DES-04", 1 ], [ "DES-05", 1 ], [ "COM-03", 1 ] ],
    "Caliente 16 oz" => [ [ "CAF-01", 20, "Café" ], [ CONDENSED, 40 ], [ "LEC-01", 260, "Leche" ],
                          [ "DES-06", 1 ], [ "DES-05", 1 ], [ "COM-03", 1 ] ],
    "Frío 16 oz" => [ [ "CAF-01", 20, "Café" ], [ CONDENSED, 30 ], [ "LEC-01", 200, "Leche" ], [ "AGU-03", 200 ],
                      [ "DES-07", 1 ], [ "DES-09", 1 ], [ "DES-08", 1 ] ]
  }.freeze

  def up
    if (old = Product.find_by("LOWER(TRIM(name)) = ?", NAME.downcase))
      old.update!(active: true)
      return say("#{NAME} ya existe")
    end

    product = Product.create!(name: NAME, kind: "bebida", subkind: "especiales", price: 105,
                              cost: COST, fixed_cost: COST, stock: STOCK, featured: true, active: true)
    sizes = group(product, "Tamaño", 0, SIZES.map { |name, extra, _| [ name, extra, nil ] }, preselect: false)
    SIZES.each_with_index { |(_, _, cost), i| sizes[i].update!(fixed_cost: cost) }
    group(product, "Café", 10, COFFEES, preselect: true)
    group(product, "Leche", 20, MILKS, preselect: false)
    sweeteners(product)
    recipe(product)
  end

  # Nunca se borra: si ya se vendió, sus ventas siguen intactas.
  def down
    Product.where("LOWER(TRIM(name)) = ?", NAME.downcase).update_all(active: false)
  end

  private

  def recipe(product)
    lines = RECIPE.flat_map { |size, rows| rows.map { |cod, quantity, slot| [ cod, quantity, slot, size ] } }
    lines.each_with_index do |(cod, quantity, slot, size), i|
      ingredient = insumo(cod)
      next say("#{NAME}: no existe #{cod} en el POS, se salta esa línea de la receta") unless ingredient
      RecipeLine.create!(product: product, ingredient: ingredient, quantity: quantity, slot: slot, size: size, position: i)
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
