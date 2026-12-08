# Desde la "Producción" del 4 de dic, los sándwiches vendidos no descontaron
# nada del inventario (ni el aderezo), y solo se registró una producción.
# Corrección (Diego 2026-12-06):
# - Cada sándwich vendido (pedido cobrado, no devuelto) descuenta ahora su
#   receta completa con el pan y el aderezo que se eligieron, como cualquier
#   venta (movimiento "venta" ligado al pedido, nota "Corrección").
# - Las producciones viejas se anulan: lo que descontaron regresa, porque
#   esos sándwiches ya se cuentan en sus ventas. El contador de preparados
#   quedó en 0; lo que esté hecho en el refri se registra en Preparación.
# Solo agrega movimientos: no borra ni cambia ventas.
class BackfillSandwichDeductions < ActiveRecord::Migration[8.1]
  NOTE = "Corrección: sándwich vendido sin descontar (4–6 dic)".freeze

  def up
    items = OrderItem.joins(:order).where(inventory_status: "produccion", orders: { status: "completed" })
                     .includes(:order, :removed_ingredients, :extras,
                               chosen_options: { option_choice: [ :ingredient, { option_choice_ingredients: :ingredient } ] },
                               product: [ { recipe_lines: :ingredient }, { product_ingredients: :ingredient } ])
    count = 0
    items.find_each do |item|
      result = Inventory::Deduction.for(item)
      result.amounts.each do |ingredient, amount|
        next unless amount.positive?
        ingredient.apply_movement!(-amount, kind: "venta", order: item.order, order_item: item,
                                   user: item.order.user, note: "#{NOTE} · pedido ##{item.order_id}")
      end
      item.update_column(:inventory_status, result.status)
      count += 1
    end
    say "Sándwiches corregidos: #{count}"

    Production.where(kind: "sandwich", annulled_at: nil).find_each do |production|
      production.movements.includes(:ingredient).each do |m|
        m.ingredient.apply_movement!(-m.quantity.to_d, kind: m.kind, note: "Corrección: anulación de #{production.note_text}")
      end
      production.update_columns(annulled_at: Time.current)
      say "Producción ##{production.id} anulada (#{production.quantity})"
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
