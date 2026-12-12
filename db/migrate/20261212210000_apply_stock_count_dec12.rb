# Conteo físico que mandó Diego el 12 dic a la 1:47 PM Mazatlán (20:47 UTC)
# de las piezas de la tarjeta "Conteo de stock" del corte de caja.
# Cada insumo queda en: conteo + todo lo que se movió después de esa hora
# (ventas, devoluciones, entradas, mermas), para no perder lo vendido
# mientras se publica. Solo agrega un movimiento "ajuste" por la diferencia;
# no toca ventas ni borra nada. Si ya corrió (existe la nota), no hace nada.
class ApplyStockCountDec12 < ActiveRecord::Migration[8.1]
  NOTE = "Conteo físico 12 dic 1:47 PM (Diego)".freeze
  COUNTED_AT = Time.utc(2026, 12, 12, 20, 47)

  # COD => piezas contadas
  COUNT = {
    "POS-04" => 10,  # Rol de canela
    "POS-02" => 15,  # Panqué de plátano
    "POS-03" => 14,  # Pie
    "EMB-05" => 10,  # CIAO
    "POS-211" => 7,  # Agua de coco (embotellada, no la orgánica)
    "EMB-03" => 17,  # Coca
    "EMB-01" => 21,  # Agua Botella (13 + 8)
    "EMB-04" => 13,  # Coca light
    "EMB-02" => 9    # Agua Mineral
  }.freeze

  def up
    return say("Ya estaba aplicado, nada que hacer") if InventoryMovement.where(note: NOTE).exists?

    COUNT.each do |code, counted|
      ing = Ingredient.find_by(external_id: code, archived_at: nil)
      next say("No existe #{code}, se salta") unless ing

      moved = ing.inventory_movements.where("created_at > ?", COUNTED_AT).sum(:quantity).to_d
      target = counted.to_d + moved
      target = 0.to_d if target.negative?
      delta = target - ing.stock.to_d
      next say("#{code} #{ing.name}: ya estaba en #{target.to_f}") if delta.zero?

      before = ing.stock.to_f
      ing.apply_movement!(delta, kind: "ajuste", note: NOTE)
      say "#{code} #{ing.name}: #{before} → #{target.to_f} (contado #{counted}, después #{moved.to_f})"
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
