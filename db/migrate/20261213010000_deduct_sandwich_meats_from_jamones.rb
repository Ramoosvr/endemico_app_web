# Diego (12/12): el sándwich lleva 3 carnes de 20 g (pechuga, jamón y roast
# beef) y las 3 salen del paquete "Jamones" (ALI-01): 60 g por sándwich.
# "Variedad de carnes frías" ya no se usa (archivada desde el 7 dic, stock 0).
# Desde que se archivó, la pechuga y el roast beef no se descontaban de nada:
# solo salían 20 g de Jamones por sándwich.
#
# Desde el cierre del domingo 6 dic (el conteo real que ya está aplicado),
# a cada preparación de sándwich y a cada sándwich vendido sin preparar que
# descontó 20 g de Jamones por pieza le agrega los 40 g que faltaron, con el
# mismo tipo de movimiento (produccion / venta, ligado al pedido para que
# Ganancias tome el costo). Se saltan las preparaciones anuladas, los pedidos
# devueltos al stock y lo que ya descontó 60 g con la receta nueva.
# También pide "Actualizar recetas" para que la receta nueva llegue al POS.
# Solo agrega movimientos; si ya corrió (existe la nota), no hace nada.
class DeductSandwichMeatsFromJamones < ActiveRecord::Migration[8.1]
  NOTE = "Corrección: pechuga y roast beef del sándwich (40 g de Jamones)".freeze
  SUNDAY_CLOSE = Time.utc(2026, 12, 7, 2, 0)
  OLD_PER_PIECE = 20
  MISSING_PER_PIECE = 40

  def up
    request_recipe_refresh

    return say("Ya estaba aplicado, nada que hacer") if InventoryMovement.where("note LIKE ?", "#{NOTE}%").exists?

    jamones = Ingredient.find_by(external_id: "ALI-01", archived_at: nil)
    return say("No existe Jamones (ALI-01) activo, no se cambia nada") unless jamones
    sandwich = Product.where("LOWER(TRIM(name)) = 'sandwich'").first
    return say("No existe el producto Sandwich, no se cambia nada") unless sandwich

    fix_productions(jamones, sandwich)
    fix_sales(jamones, sandwich)
    say "Jamones queda en #{jamones.reload.stock.to_f} g"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  def fix_productions(jamones, sandwich)
    Production.where(product_id: sandwich.id, annulled_at: nil)
              .where("created_at >= ?", SUNDAY_CLOSE).order(:id).each do |prod|
      pieces = prod.quantity.to_i
      next if pieces <= 0

      moved = jamones.inventory_movements.where(kind: "produccion")
                     .where("note LIKE ?", "Preparación ##{prod.id}:%").sum(:quantity).to_d
      next unless (-moved - OLD_PER_PIECE * pieces).abs < 0.01

      delta = -MISSING_PER_PIECE * pieces
      jamones.apply_movement!(delta, kind: "produccion", note: "#{NOTE} · Preparación ##{prod.id} × #{pieces}")
      say "Preparación ##{prod.id}: #{pieces} sándwich(es), #{delta} g"
    end
  end

  def fix_sales(jamones, sandwich)
    OrderItem.joins(:order).where(product_id: sandwich.id)
             .where("orders.completed_at >= ?", SUNDAY_CLOSE).order(:id).each do |item|
      pieces = item.quantity.to_i
      next if pieces <= 0

      moves = jamones.inventory_movements.where(order_item_id: item.id)
      # Devuelto al stock: el jamón ya regresó.
      next if moves.where(kind: "devolucion").exists?

      sold = moves.where(kind: "venta").sum(:quantity).to_d
      # Vendido de los ya preparados (0 g aquí) o ya con la receta nueva (60 g).
      next unless (-sold - OLD_PER_PIECE * pieces).abs < 0.01

      delta = -MISSING_PER_PIECE * pieces
      jamones.apply_movement!(delta, kind: "venta", order: item.order, order_item: item,
                                     note: "#{NOTE} · pedido ##{item.order_id}")
      say "Pedido ##{item.order_id}: #{pieces} sándwich(es), #{delta} g"
    end
  end

  # Lo mismo que presionar "Actualizar recetas" (Ingredientes > Recetas).
  def request_recipe_refresh
    execute <<~SQL
      INSERT INTO settings (key, value, created_at, updated_at)
      VALUES ('matriz_recetas_pedidas_at', #{quote(Time.current.iso8601)}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = CURRENT_TIMESTAMP
    SQL
  end
end
