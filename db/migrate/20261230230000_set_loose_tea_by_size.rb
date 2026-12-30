# Diego (30/12): los 3 tés de bolsa llevan 4 g en el de 12 oz y 6 g en el de
# 16 oz, caliente y frío (antes 15 g en todos). Los de sobre siguen en 1 sobre.
# Como cambia por tamaño, los gramos van en la receta ("Sabor") y cada sabor de
# bolsa solo dice cuál té es.
# El costo es el Costo Total de sus tarjetas en Matriz.
# Solo cambia recetas y costos de estos dos productos; no toca ventas ni inventario.
class SetLooseTeaBySize < ActiveRecord::Migration[8.1]
  BASE = "TES-22".freeze # el de la tarjeta (Assam)
  LOOSE = { "Negro (Assam)" => "TES-22", "Verde (Temple of Heaven)" => "TES-21", "Almendras a la canela" => "TES-20" }.freeze

  # producto => costo, gramos por tamaño (nil = un solo tamaño), costo por tamaño
  TEAS = {
    "Té caliente" => { cost: 13.83, grams: { "12 oz" => 4, "16 oz" => 6 }, sizes: { "12 oz" => 13.83, "16 oz" => 17.14 } },
    "Té helado" => { cost: 19.84, grams: { nil => 6 }, sizes: {} }
  }.freeze

  def up
    teas = LOOSE.values.index_with { |cod| Ingredient.active.find_by(external_id: cod) }
    return say("Falta un té de bolsa en el POS, no se cambia nada") if teas.values.any?(&:nil?)

    TEAS.each do |name, spec|
      product = Product.find_by(name: name)
      next say("#{name} no existe en el POS") unless product

      product.update!(cost: spec[:cost], fixed_cost: spec[:cost])
      spec[:sizes].each { |size, cost| choice(product, "Tamaño", size)&.update!(fixed_cost: cost) }
      LOOSE.each { |flavor, cod| use_recipe_grams(choice(product, "Sabor", flavor), teas[cod]) }
      spec[:grams].each { |size, grams| set_grams(product, teas[BASE], size, grams) }
    end
  end

  # Son datos: para regresar una cantidad se cambia en Matriz y se usa "Actualizar recetas".
  def down; end

  private

  def use_recipe_grams(option, tea)
    return unless option
    option.update!(ingredient: tea)
    OptionChoiceIngredient.where(option_choice: option, ingredient: tea).destroy_all
  end

  def set_grams(product, tea, size, grams)
    line = RecipeLine.find_or_initialize_by(product: product, slot: "Sabor", size: size)
    line.position = RecipeLine.where(product: product).maximum(:position).to_i + 1 if line.new_record?
    line.update!(ingredient: tea, quantity: grams)
  end

  def choice(product, group, name)
    OptionChoice.joins(:option_group).find_by(name: name, option_groups: { product_id: product.id, name: group })
  end
end
