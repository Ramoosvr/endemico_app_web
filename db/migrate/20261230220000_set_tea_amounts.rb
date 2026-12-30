# Diego (30/12): lo que descuenta cada sabor de Té caliente (12 y 16 oz) y Té helado:
# - Los 3 de bolsa llevan 15 g (antes 3 g).
# - Los 5 de sobre llevan 1 sobre (antes no descontaban).
# El costo es el Costo Total de sus tarjetas en Matriz, ya con 15 g.
# Solo cambia recetas y costos de estos dos productos; no toca ventas ni inventario.
class SetTeaAmounts < ActiveRecord::Migration[8.1]
  # sabor => [insumo (COD), cantidad]
  AMOUNTS = {
    "Negro (Assam)" => [ "TES-22", 15 ], "Verde (Temple of Heaven)" => [ "TES-21", 15 ],
    "Almendras a la canela" => [ "TES-20", 15 ],
    "Limón (sobre)" => [ "TES-31", 1 ], "Limón con jengibre (sobre)" => [ "TES-32", 1 ],
    "Manzana canela (sobre)" => [ "TES-33", 1 ], "Verde (sobre)" => [ "TES-34", 1 ], "Negro (sobre)" => [ "TES-35", 1 ]
  }.freeze

  # producto => [costo, costo por tamaño]
  COSTS = {
    "Té caliente" => [ 29.67, { "12 oz" => 29.67, "16 oz" => 30.10 } ],
    "Té helado" => [ 32.80, {} ]
  }.freeze

  def up
    COSTS.each do |name, (cost, sizes)|
      product = Product.find_by(name: name)
      next say("#{name} no existe en el POS") unless product

      product.update!(cost: cost, fixed_cost: cost)
      sizes.each { |size, size_cost| choice(product, "Tamaño", size)&.update!(fixed_cost: size_cost) }
      AMOUNTS.each { |flavor, (cod, quantity)| set_amount(product, flavor, cod, quantity) }
    end
  end

  # Son datos: para regresar una cantidad se cambia en Matriz y se usa "Actualizar recetas".
  def down; end

  private

  def set_amount(product, flavor, cod, quantity)
    option = choice(product, "Sabor", flavor)
    ingredient = Ingredient.active.find_by(external_id: cod)
    return say("#{product.name}: falta #{flavor} o #{cod}, se deja como estaba") unless option && ingredient

    OptionChoiceIngredient.find_or_initialize_by(option_choice: option, ingredient: ingredient)
                          .update!(quantity_per_unit: quantity)
  end

  def choice(product, group, name)
    OptionChoice.joins(:option_group).find_by(name: name, option_groups: { product_id: product.id, name: group })
  end
end
