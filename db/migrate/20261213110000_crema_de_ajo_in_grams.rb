# Crema de ajo (POS-212) ahora es un aderezo PREPARADO en gramos, como el
# pesto: su tarjeta en el Recetario (80 g ajo, 30 ml aceite, 50 g tomate
# cherry, 5 g sazonador → 165 g) y la fila "preparacion" en Equivalencias.
# El stock viejo (266 "pza") no eran gramos. Diego (13 dic, 11:21 AM
# Mazatlán): "Tenemos 0, se tiene que preparar".
#
# Pasa la unidad a "gr" y deja el stock en 0 más lo que se movió después de
# esa hora, con un movimiento "ajuste". No toca ventas ni borra nada. Si ya
# corrió (existe la nota), no hace nada.
class CremaDeAjoInGrams < ActiveRecord::Migration[8.1]
  CODE = "POS-212".freeze
  NOTE = "Crema de ajo pasa a gramos: conteo 0 g 13 dic 11:21 AM (Diego)".freeze
  COUNTED_AT = Time.utc(2026, 12, 13, 18, 21)

  def up
    ing = Ingredient.find_by(external_id: CODE, archived_at: nil)
    return say("No existe #{CODE}, se salta") unless ing
    return say("Ya estaba aplicado, nada que hacer") if InventoryMovement.where(note: NOTE).exists?

    ing.update_columns(unit: "gr", updated_at: Time.current) unless ing.unit == "gr"

    moved = ing.inventory_movements.where("created_at > ?", COUNTED_AT).sum(:quantity).to_d
    target = [ moved, 0.to_d ].max
    delta = target - ing.stock.to_d
    before = ing.stock.to_f
    ing.apply_movement!(delta, kind: "ajuste", note: NOTE) unless delta.zero?
    say "#{CODE} #{ing.name}: #{before} → #{target.to_f} gr"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
