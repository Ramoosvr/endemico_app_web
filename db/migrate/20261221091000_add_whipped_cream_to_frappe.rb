# Diego (21 dic): la crema batida va dentro de la receta del Frappé, sin
# cobro extra, pero nada la descontaba: en cada conteo salía como merma.
# El Frappé pide "Crema batida" (Con / Sin); "Con" descuenta Crema batida
# (LEC-08). Los gramos son un estimado de Diego (20) hasta que los confirme:
# se cambian en Matriz › Equivalencias POS o en el Backoffice.
# No toca ventas ni inventario. Si el grupo ya existe, no hace nada.
class AddWhippedCreamToFrappe < ActiveRecord::Migration[8.1]
  GROUP = "Crema batida".freeze
  GRAMS = 20

  def up
    frappe = Product.find_by("LOWER(TRIM(name)) = ?", "frappé")
    return say("No hay producto Frappé, no se cambia nada") unless frappe
    if (old = OptionGroup.find_by(product_id: frappe.id, name: GROUP))
      old.update!(active: true)
      return say("El Frappé ya tiene #{GROUP}")
    end

    cream = Ingredient.find_by(external_id: "LEC-08", archived_at: nil)
    group = OptionGroup.create!(product: frappe, name: GROUP, required: true, selection_mode: "single",
                                position: 40, preselect_first: false, active: true)
    with = OptionChoice.create!(option_group: group, name: "Con crema batida", extra_price: 0, position: 0,
                                default_selected: false, available: true, active: true)
    OptionChoice.create!(option_group: group, name: "Sin crema batida", extra_price: 0, position: 1,
                         default_selected: false, available: true, active: true)
    OptionChoiceIngredient.create!(option_choice: with, ingredient: cream, quantity_per_unit: GRAMS) if cream
  end

  def down
    OptionGroup.where(name: GROUP).joins(:product).where("LOWER(TRIM(products.name)) = ?", "frappé").update_all(active: false)
  end
end
