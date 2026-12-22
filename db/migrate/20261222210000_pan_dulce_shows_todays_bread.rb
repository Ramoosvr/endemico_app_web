# Diego (22/12): al cobrar un Pan dulce solo deben salir los panes que hay ese
# día. El grupo "Pan" queda marcado "solo lo que hay": un pan sin piezas no
# aparece, y uno nuevo que llega (donas, bisquet…) se agrega solo.
# Solo agrega una columna y opciones; no toca ventas ni stock.
class PanDulceShowsTodaysBread < ActiveRecord::Migration[8.1]
  def up
    add_column :option_groups, :only_in_stock, :boolean, default: false, null: false
    OptionGroup.reset_column_information

    group = OptionGroup.joins(:product)
                       .where(active: true, products: { active: true })
                       .find_by("LOWER(TRIM(products.name)) = 'pan dulce' AND LOWER(TRIM(option_groups.name)) = 'pan'")
    return unless group

    group.update!(only_in_stock: true)
    # Los panes que ya habían llegado y no tenían botón.
    Ingredient.active.order(:id).each { |ing| Catalog::DailyBread.offer!(ing) }
  end

  def down
    remove_column :option_groups, :only_in_stock
  end
end
