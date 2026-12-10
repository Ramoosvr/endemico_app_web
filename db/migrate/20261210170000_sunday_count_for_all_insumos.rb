# Regla de Diego (2026-12-10): la "Copia de Inventario" del domingo 6 dic es
# lo correcto para TODOS los insumos. Cada insumo queda en:
#   conteo del domingo + todo lo que se movió después del cierre
#   (ventas, preparación, entradas, mermas, devoluciones y correcciones),
# SIN usar los conteos capturados entre semana. Si el resultado es negativo
# queda en 0 (no había en el conteo y no se registró entrada).
# Solo agrega un movimiento "ajuste" por la diferencia; no borra nada.
# Antes registra lo que Diego confirmó (2026-12-10) que pasó entre semana y
# no quedó bien en el POS: mercancía que llegó y se capturó como conteo,
# lechuga de 7 sándwiches preparados que no se descontó y los ingredientes
# del pesto del 9 dic (se capturó en "Llegó mercancía" y no en Preparación).
# Si ya corrió (existe la nota), no hace nada.
class SundayCountForAllInsumos < ActiveRecord::Migration[8.1]
  NOTE = "Conteo real domingo 6 dic para todos (Copia de inventario)".freeze
  SUNDAY_CLOSE = Time.utc(2026, 12, 7, 2, 0) # domingo 7 PM Mazatlán

  # COD => conteo del domingo, en la unidad del insumo
  COPIA = {
    "CAF-01" => 11260,
    "CAF-02" => 820,
    "AGU-01" => 0,
    "AGU-02" => 12,
    "AGU-04" => 11,
    "ALI-36" => 7000,
    "AGU-03" => 35000,
    "LEC-01" => 7000,
    "LEC-02" => 52000,
    "LEC-03" => 7000,
    "LEC-04" => 5676,
    "LEC-05" => 7568,
    "ALI-37" => 0,
    "ALI-35" => 0,
    "LEC-06" => 3920,
    "LEC-07" => 300,
    "LEC-08" => 850,
    "POL-01" => 0,
    "POL-02" => 0,
    "POL-09" => 76,
    "POL-10" => 4400,
    "POL-11" => 4600,
    "POL-12" => 4080,
    "POL-13" => 1974,
    "POS-06" => 1170,
    "POS-07" => 1634,
    "POS-08" => 1764,
    "TES-01" => 0,
    "TES-02" => 0,
    "TES-03" => 0,
    "TES-04" => 800,
    "TES-05" => 0,
    "TES-06" => 350,
    "TES-07" => 700,
    "TES-08" => 400,
    "TES-09" => 790,
    "TES-11" => 900,
    "TES-10" => 0,
    "END-01" => 0,
    "END-02" => 1204,
    "END-03" => 550,
    "END-04" => 620,
    "END-05" => 200,
    "DES-01" => 6,
    "DES-02" => 0,
    "DES-03" => 0,
    "DES-04" => 103,
    "DES-05" => 43,
    "DES-06" => 99,
    "DES-07" => 0,
    "DES-09" => 65,
    "DES-08" => 542,
    "ALI-01" => 2772,
    "ALI-03" => 0,
    "ALI-04" => 530,
    "ALI-05" => 678,
    "ALI-06" => 2126,
    "ALI-07" => 828,
    "ALI-08" => 1557,
    "ALI-09" => 410,
    "ALI-10" => 0,
    "ALI-11" => 8,
    "ALI-12" => 0,
    "ALI-13" => 0,
    "ALI-14" => 850,
    "ALI-15" => 380,
    "ALI-16" => 0,
    "ALI-17" => 1500,
    "ALI-18" => 1062,
    "ALI-19" => 0,
    "ALI-20" => 125,
    "ALI-21" => 2200,
    "ALI-22" => 1634,
    "ALI-23" => 226,
    "ALI-24" => 484,
    "ALI-25" => 1586,
    "ALI-26" => 765,
    "ALI-27" => 0,
    "ALI-28" => 720,
    "ALI-29" => 978,
    "ALI-30" => 35,
    "ALI-31" => 155,
    "ALI-32" => 108,
    "ALI-33" => 20,
    "ALI-34" => 40,
    "ALI-38" => 1120,
    "ALI-39" => 1120,
    "ALI-40" => 1369,
    "ALI-41" => 0,
    "ALI-42" => 1100,
    "ADE-01" => 246,
    "ADE-02" => 291,
    "EMB-01" => 38,
    "EMB-02" => 11,
    "EMB-03" => 20,
    "EMB-04" => 21,
    "EMB-05" => 12,
    "POS-02" => 1,
    "POS-03" => 3,
    "POS-04" => 4,
    "COM-01" => 0,
    "COM-02" => 0,
    "COM-03" => 71,
    "COM-04" => 270,
    "COM-05" => 780,
    "COM-06" => 300,
    "COM-07" => 300,
    "COM-08" => 968,
    "POL-07" => 1700,
    "POL-08" => 1362,
    "POS-212" => 306, # CREMA DE AJO (ADE-03 en la Copia)
    "ALI-02" => 0 # Variedad de carnes frías (archivada)
  }.freeze

  # [ COD, cantidad, tipo, nota ]: lo que pasó y no se registró bien
  MISSED = [
    [ "ALI-17", 800, "compra", "Lechuga que llegó el 9 dic (se capturó como conteo)" ],
    [ "ALI-17", -210, "produccion", "Lechuga de 7 sándwiches preparados el 8 dic (no se descontó)" ],
    [ "END-02", 2000, "compra", "Azúcar mascabado que llegó el 7 dic (se capturó como conteo)" ],
    [ "ALI-35", 2000, "compra", "Crema de coco que llegó el 7 dic (se capturó como conteo)" ],
    [ "CAF-01", -20, "venta", "Latte de cortesía #498 del 7 dic (no descontó)" ],
    [ "LEC-01", -210, "venta", "Latte de cortesía #498 del 7 dic (no descontó)" ],
    [ "DES-04", -1, "venta", "Latte de cortesía #498 del 7 dic (no descontó)" ],
    [ "DES-05", -1, "venta", "Latte de cortesía #498 del 7 dic (no descontó)" ],
    [ "COM-03", -1, "venta", "Latte de cortesía #498 del 7 dic (no descontó)" ]
  ].freeze
  PESTO_GRAMS = 210
  PESTO_NOTE = "Ingredientes del pesto del 9 dic (210 g, se capturó en Llegó mercancía)".freeze

  def up
    return say("Ya estaba aplicado, nada que hacer") if InventoryMovement.where(note: NOTE).exists?

    record_missed

    COPIA.each do |code, counted|
      ing = Ingredient.find_by(external_id: code)
      next say("No existe #{code}, se salta") unless ing

      moved = ing.inventory_movements.where("created_at > ?", SUNDAY_CLOSE)
                 .where.not("kind = 'ajuste' AND note LIKE 'Conteo%'")
                 .where.not("kind = 'compra' AND note = 'Alta en el POS'")
                 .sum(:quantity).to_d
      target = counted.to_d + moved
      target = 0.to_d if target.negative?
      delta = target - ing.stock.to_d
      next if delta.zero?

      before = ing.stock.to_f
      ing.apply_movement!(delta, kind: "ajuste", note: NOTE)
      say "#{code} #{ing.name}: #{before} → #{target.to_f} (domingo #{counted}, movimientos #{moved.to_f})"
    end
  end

  private

  def record_missed
    MISSED.each do |code, qty, kind, note|
      ing = Ingredient.find_by(external_id: code)
      next say("No existe #{code}, se salta") unless ing
      ing.apply_movement!(qty.to_d, kind: kind, note: note)
      say "#{code} #{ing.name}: #{kind} #{qty}"
    end

    pesto = Ingredient.find_by(external_id: "ADE-01")
    return say("No existe ADE-01, se salta el pesto") unless pesto
    PreparationLine.where(output_ingredient_id: pesto.id).includes(:ingredient).find_each do |line|
      next if line.ingredient.archived?
      used = (line.quantity_per_gram.to_d * PESTO_GRAMS).round(3)
      next unless used.positive?
      line.ingredient.apply_movement!(-used, kind: "produccion", note: PESTO_NOTE)
      say "#{line.ingredient.external_id} #{line.ingredient.name}: −#{used.to_f} (pesto)"
    end
  end

  public

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
