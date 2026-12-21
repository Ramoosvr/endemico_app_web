# Diego (21 dic): revisión de las mermas de los conteos del 13 al 20 dic.
# De la merma registrada, parte no era merma. Este cambio corrige lo que
# Diego aprobó, sin tocar ventas ni borrar nada (cada paso revisa si ya corrió):
#
# 1. Leche de coco (ALI-37): el 16 dic se capturaron a mano 10 L ("FRESKO",
#    sin ticket) que no existían; era la misma Leche Coco vainilla del ticket
#    del 14 dic. El conteo del 20/12 los sacó como merma de $565. El movimiento
#    de esa merma pasa a ser la anulación de la entrada (el stock ya está en 0)
#    y la merma queda en $0 con motivo "No era merma".
# 2. Leche Coco vainilla (LEC-09) queda como marca alterna de Leche de coco:
#    es la única de coco que hay. La opción "Leche: Coco" la descuenta primero
#    y deja de salir agotada.
# 3. Azúcar estándar (END-01): llegó en bolsa de 3 kg y el conteo pedía sobres,
#    así que el 20/12 se contó 0 y salió merma de $121. Regresa a 3,000 g, se
#    cuenta en báscula (gramos) y la merma queda en $0.
# 4. Jamones (ALI-01): la entrada del 11 dic (1 paquete Costco de 1,191 g por
#    $326.33) quedó sin costo y valuada a $0.77/g. Se le pone su costo real.
class FixInventoryReviewDec21 < ActiveRecord::Migration[8.1]
  NOT_MERMA = "No era merma".freeze
  COUNT_NOTE = "Conteo de almacén (completo 20/12)%".freeze

  def up
    Ingredient.reset_column_information
    fix_coconut_milk
    fix_sugar
    fix_ham_cost
  end

  # Solo desliga la marca alterna; las correcciones de datos se quedan
  # (regresarlas volvería a contar como merma lo que no lo fue).
  def down
    Ingredient.where(external_id: "LEC-09").update_all(alternate_of_id: nil)
  end

  private

  def fix_coconut_milk
    coco = Ingredient.find_by(external_id: "ALI-37", archived_at: nil)
    return say("Falta ALI-37 Leche de coco, no se cambia nada") unless coco

    entry = coco.inventory_movements.find_by(kind: "compra", quantity: 10_000, note: "FRESKO")
    out = coco.inventory_movements.where(kind: "merma", quantity: -10_000).where("note LIKE ?", COUNT_NOTE).first
    if entry && out
      out.update_columns(kind: "compra", updated_at: Time.current,
                         note: "#{InventoryMovement::ANNUL_NOTE}#{entry.id} · no existía (capturada sin ticket el 16 dic); " \
                               "el conteo del 20/12 la sacó como merma")
      void_merma(coco, 10_000, "entrada de 10 L capturada sin ticket el 16 dic que no existía")
      say "Leche de coco: entrada ##{entry.id} anulada, merma en $0"
    else
      say "Leche de coco: la entrada del 16 dic ya estaba corregida (o no está)"
    end

    alt = Ingredient.find_by(external_id: "LEC-09", archived_at: nil)
    return say("Falta LEC-09 Leche Coco vainilla") unless alt
    return if alt.alternate_of_id == coco.id
    alt.update!(alternate_of: coco)
    say "LEC-09 #{alt.name} es marca alterna de ALI-37 #{coco.name}"
  end

  def fix_sugar
    sugar = Ingredient.find_by(external_id: "END-01", archived_at: nil)
    return say("Falta END-01 Azúcar estándar") unless sugar

    sugar.update_columns(count_mode: "bascula", count_unit_size: nil, count_tolerance: 50, updated_at: Time.current)
    merma = pending_merma(sugar, 3_000)
    return say("Azúcar: la merma del 20/12 ya estaba corregida (o no está)") unless merma
    return say("Azúcar: el stock ya no está en 0, no se toca") unless sugar.stock.to_d.zero?

    # Costo real de la bolsa ($121 por 3,000 g), para que el lote no entre a precio de sobre.
    sugar.update_columns(unit_cost: 0.040333, cost_per_unit: 0.04)
    sugar.reload.apply_movement!(3_000, kind: "ajuste",
                                 note: "Corrección Diego 21 dic: el azúcar sí está, en bolsa de 3 kg; el conteo del 20/12 pedía sobres")
    void_merma(sugar, 3_000, "el azúcar sí está, en bolsa; el conteo pedía sobres")
    say "Azúcar estándar: de vuelta en 3,000 g, merma en $0, se cuenta en gramos"
  end

  def fix_ham_cost
    ham = Ingredient.find_by(external_id: "ALI-01", archived_at: nil)
    return unless ham
    entry = ham.inventory_movements.where(kind: "compra", quantity: 1_191, cost: nil)
               .where(created_at: Time.utc(2026, 12, 11)..Time.utc(2026, 12, 13)).first
    return say("Jamones: la entrada del 11 dic ya tenía costo (o no está)") unless entry
    entry.update_columns(cost: 326.33, unit_cost: (326.33 / 1_191).round(6), supplier: entry.supplier.presence || "Costco",
                         updated_at: Time.current)
    say "Jamones: entrada ##{entry.id} del 11 dic con su costo real ($326.33)"
  end

  def pending_merma(ing, amount)
    Merma.where(ingredient_id: ing.id, amount: amount).where("reason LIKE ?", COUNT_NOTE).where.not(motive: NOT_MERMA).first
  end

  # La merma se queda en el historial, en $0 y diciendo por qué no lo era;
  # el renglón y el total de su conteo se ajustan igual.
  def void_merma(ing, amount, why)
    merma = pending_merma(ing, amount)
    return unless merma
    was = merma.value.to_d
    merma.update_columns(value: 0, motive: NOT_MERMA, updated_at: Time.current,
                         reason: "#{NOT_MERMA}: #{why} (antes $#{format('%.0f', was)} · #{merma.reason})")
    line = StockCountLine.find_by(merma_id: merma.id)
    return unless line
    line.update_columns(value: 0, updated_at: Time.current)
    count = line.stock_count
    count.update_columns(merma_value: count.lines.where("value < 0").sum(:value).abs, updated_at: Time.current)
  end
end
