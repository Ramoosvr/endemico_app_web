# Diego (13 dic): el "Agua mineral" que se vende es Topo Chico (AGU-04), no
# San Pellegrino (EMB-02). Las recetas con agua mineral (Refresher) ya usan
# Topo Chico. Este cambio:
# - pasa la receta del producto "Agua mineral" de EMB-02 a AGU-04 (1 pza)
#   y su costo al precio unitario de la Topo Chico;
# - renombra EMB-02 a "San Pellegrino" para distinguirla en corte y alertas;
# - deja San Pellegrino en 0 (conteo de Diego) con un movimiento "ajuste".
# No toca ventas ni borra nada. Si ya corrió, no hace nada.
class AguaMineralDeductsTopoChico < ActiveRecord::Migration[8.1]
  NOTE = "Conteo Diego 13 dic: San Pellegrino en 0 (el Agua mineral es Topo Chico)".freeze

  def up
    topo = Ingredient.find_by(external_id: "AGU-04", archived_at: nil)
    pelle = Ingredient.find_by(external_id: "EMB-02", archived_at: nil)
    return say("No existe Topo Chico (AGU-04), no se cambia nada") unless topo

    product = Product.where(active: true).find_by("LOWER(TRIM(name)) = ?", "agua mineral")
    if product
      lines = RecipeLine.where(product_id: product.id)
      lines = lines.where(ingredient_id: pelle.id) if pelle
      changed = lines.update_all(ingredient_id: topo.id, updated_at: Time.current)
      if changed.zero? && !RecipeLine.exists?(product_id: product.id, ingredient_id: topo.id)
        RecipeLine.create!(product_id: product.id, ingredient_id: topo.id, quantity: 1, position: 0, from_pos: true)
        changed = 1
      end
      cost = topo.cost_per_unit.to_d
      product.update_columns(cost: cost, fixed_cost: cost, updated_at: Time.current) if cost.positive?
      say "Agua mineral (##{product.id}): #{changed} línea(s) → Topo Chico, costo #{cost.to_f}"
    else
      say "No hay producto Agua mineral activo"
    end

    if pelle && pelle.name != "San Pellegrino"
      old_name = pelle.name
      pelle.update_columns(name: "San Pellegrino", updated_at: Time.current)
      say "EMB-02: nombre #{old_name} → San Pellegrino"
    end

    if pelle && !InventoryMovement.where(note: NOTE).exists? && pelle.stock.to_d.positive?
      before = pelle.stock.to_f
      pelle.apply_movement!(-pelle.stock.to_d, kind: "ajuste", note: NOTE)
      say "EMB-02 #{pelle.name}: #{before} → 0"
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
