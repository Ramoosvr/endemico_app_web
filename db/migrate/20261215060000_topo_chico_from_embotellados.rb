# Diego (14 dic): el Topo Chico estaba repetido. El 14 dic se archivó AGU-04
# (Agua e hielo) y se dio de alta EMB-06 "TOPO CHICO" en Embotellados, que es
# el que vende el producto "Topo chico". En Matriz se dejó solo la fila de
# Embotellados (EMB-06) con los datos buenos de AGU-04. Este cambio:
# - pasa a EMB-06 las recetas que seguían en el Topo Chico archivado
#   (Refresher: 1 pza);
# - descuenta de EMB-06 los Refresher vendidos después de archivar AGU-04
#   (esas ventas no descontaron su Topo Chico);
# - pone el costo del producto "Topo chico" en el precio unitario de Matriz.
# No toca ventas ni borra nada. Si ya corrió, no hace nada.
class TopoChicoFromEmbotellados < ActiveRecord::Migration[8.1]
  CATCH_UP_NOTE = "Refresher sin descontar Topo Chico (AGU-04 archivado 14 dic)".freeze
  UNIT_COST = 12

  def up
    topo = Ingredient.find_by(external_id: "EMB-06", archived_at: nil)
    return say("No existe Topo Chico (EMB-06), no se cambia nada") unless topo

    old_ids = Ingredient.where("external_id = 'AGU-04' OR external_id LIKE 'AGU-04-ANT-%'")
                        .where.not(id: topo.id).pluck(:id)
    archived_at = Ingredient.where(id: old_ids).maximum(:archived_at)

    if old_ids.any?
      moved = RecipeLine.where(ingredient_id: old_ids).update_all(ingredient_id: topo.id, updated_at: Time.current)
      say "Recetas → EMB-06: #{moved} línea(s)"
    end

    catch_up_refreshers(topo, archived_at) if archived_at

    product = Product.where(active: true).find_by("LOWER(TRIM(name)) = ?", "topo chico")
    if product
      cost = topo.cost_per_unit.to_d.positive? ? topo.cost_per_unit.to_d : UNIT_COST.to_d
      product.update_columns(cost: cost, fixed_cost: cost, updated_at: Time.current)
      say "Topo chico (##{product.id}): costo #{cost.to_f}"
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  def catch_up_refreshers(topo, since)
    return if InventoryMovement.where(note: CATCH_UP_NOTE).exists?

    refresher = Product.find_by("LOWER(TRIM(name)) = ?", "refresher")
    return unless refresher

    per_drink = RecipeLine.where(product_id: refresher.id, ingredient_id: topo.id).sum(:quantity).to_d
    return if per_drink.zero?

    sold = OrderItem.joins(:order)
                    .where(product_id: refresher.id, orders: { status: %w[open completed] })
                    .where("order_items.created_at > ?", since)
                    .sum(:quantity)
    return say("Refresher vendidos desde #{since}: 0") if sold.zero?

    topo.apply_movement!(-(per_drink * sold), kind: "ajuste", note: CATCH_UP_NOTE)
    say "Refresher vendidos desde #{since}: #{sold} → −#{(per_drink * sold).to_f} Topo Chico"
  end
end
