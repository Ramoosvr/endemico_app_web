# Conteo real del domingo 6 dic (Diego, 2026-12-10): el conteo a mano quedó en
# la pestaña "Copia de Inventario" de Matriz y nunca entró al POS.
# Para cada insumo que NO se volvió a contar en el POS después del domingo se
# suma o resta la diferencia (conteo real − lo que marcaba el sistema al
# cierre del domingo), así se respetan las ventas, entradas y preparaciones
# de lunes a miércoles. No se incluyen (pendientes de Diego): Leche
# deslactosada light, Baguette reposada y Tapa para vaso transparente.
# También corrige 5 chais de cortesía (7-9 dic) sin sabor que descontaron
# Tigre en vez del sabor por omisión.
# Solo agrega movimientos "ajuste"; no borra ni cambia nada más. Si ya corrió
# (existe la nota), no hace nada.
class ApplySundayCountDec6 < ActiveRecord::Migration[8.1]
  NOTE = "Conteo real domingo 6 dic (Copia de inventario)".freeze
  # Cierre del domingo (7 PM Mazatlán). Un insumo con un conteo después de
  # esta hora (en el POS o escrito a mano en Matriz) ya está bien: se salta.
  SUNDAY_CLOSE = Time.utc(2026, 12, 7, 2, 0)
  CHAI_NOTE = "Corrección chais de cortesía sin sabor 7-9 dic (descontaron Tigre)".freeze

  # [ COD, diferencia ] en la unidad del insumo
  SUNDAY = [
      [ "ADE-02", 58 ], # Aderezo chipotle: sistema 233 → conteo 291
      [ "AGU-04", -1 ], # Topo Chico: sistema 12 → conteo 11
      [ "ALI-01", -2543 ], # Jamones: sistema 5315 → conteo 2772
      [ "ALI-03", -600 ], # Tocino rebanada gruesa: sistema 600 → conteo 0
      [ "ALI-04", -482 ], # Queso parmesano: sistema 1012 → conteo 530
      [ "ALI-06", 1282 ], # Queso americano: sistema 844 → conteo 2126
      [ "ALI-07", -80 ], # Mantequilla: sistema 908 → conteo 828
      [ "ALI-08", -163 ], # Yogurt Griego: sistema 1720 → conteo 1557
      [ "ALI-12", -3 ], # Hogaza de centeno: sistema 3 → conteo 0
      [ "ALI-13", -1814 ], # Tomate cherry mixto: sistema 1814 → conteo 0
      [ "ALI-14", -1231 ], # Jitomate saladet: sistema 2081 → conteo 850
      [ "ALI-15", -85 ], # Champiñón: sistema 465 → conteo 380
      [ "ALI-18", 1062 ], # Ajo pelado bote: sistema 0 → conteo 1062
      [ "ALI-19", -45 ], # Romero: sistema 45 → conteo 0
      [ "ALI-21", -250 ], # Aceite de oliva: sistema 2450 → conteo 2200
      [ "ALI-22", -216 ], # Mayonesa: sistema 1850 → conteo 1634
      [ "ALI-24", -616 ], # Chiles chipotle: sistema 1100 → conteo 484
      [ "ALI-28", -10 ], # Pistache sin semilla: sistema 730 → conteo 720
      [ "ALI-36", -2000 ], # Agua de coco orgánica: sistema 9000 → conteo 7000
      [ "ALI-38", 817 ], # Canela molida: sistema 303 → conteo 1120
      [ "ALI-39", 85 ], # Frutos rojos (bolsa): sistema 1035 → conteo 1120
      [ "ALI-41", -2003 ], # Mango (bolsa): sistema 2003 → conteo 0
      [ "ALI-42", -1274 ], # Piña (bolsa): sistema 2374 → conteo 1100
      [ "DES-01", -37 ], # Vaso 4 oz: sistema 43 → conteo 6
      [ "DES-04", 81 ], # Vaso 12 oz: sistema 22 → conteo 103
      [ "DES-05", -27 ], # Tapa 12 y 16 oz: sistema 70 → conteo 43
      [ "DES-06", 51 ], # Vaso 16 oz: sistema 48 → conteo 99
      [ "DES-07", -25 ], # Vaso 16oz: sistema 25 → conteo 0
      [ "END-03", -100 ], # Splenda: sistema 650 → conteo 550
      [ "END-04", -30 ], # Svetia: sistema 650 → conteo 620
      [ "END-05", -40 ], # Monk fruit: sistema 240 → conteo 200
      [ "LEC-03", -1990 ], # Leche de avena: sistema 8990 → conteo 7000
      [ "LEC-04", 446 ], # Leche de almendra: sistema 5230 → conteo 5676
      [ "LEC-05", -2512 ], # Leche de soya: sistema 10080 → conteo 7568
      [ "LEC-06", -1390 ], # Crema para batir: sistema 5310 → conteo 3920
      [ "LEC-07", -1380 ], # Half & Half: sistema 1680 → conteo 300
      [ "LEC-08", -300 ], # Crema batida: sistema 1150 → conteo 850
      [ "POL-02", -1000 ], # Taro en polvo: sistema 1000 → conteo 0
      [ "POL-10", -225 ], # Salsa Chocolate: sistema 4625 → conteo 4400
      [ "POL-11", -1265 ], # Salsa Caramelo: sistema 5865 → conteo 4600
      [ "POS-04", 1 ], # Rol de canela: sistema 3 → conteo 4
      [ "TES-04", -455 ], # Jarabe Vainilla Francesa: sistema 1255 → conteo 800
      [ "TES-05", -640 ], # Jarabe Vainilla Sugar Free: sistema 640 → conteo 0
      [ "TES-06", 34 ], # Jarabe Caramelo Sugar Free: sistema 316 → conteo 350
      [ "TES-07", -235 ], # Jarabe Plátano: sistema 935 → conteo 700
      [ "TES-08", -320 ], # Jarabe Coco: sistema 720 → conteo 400
      [ "POL-07", 338 ], # Base para frappé vainilla latte: sistema 1362 → conteo 1700
      [ "POL-08", 1062 ] # Base para frappé latte: sistema 300 → conteo 1362
  ].freeze

  CHAIS = [
      [ "POS-08", 150 ],  # Chai Tigre Especias: 5 × 30 g de más
      [ "POS-06", -120 ], # Chai Flamingo Vainilla SF: 4 calientes (default Vainilla sugar free)
      [ "POS-07", -30 ]   # Chai Elephant Vainilla: 1 Iced Chai (default Vainilla)
  ].freeze

  def up
    if InventoryMovement.where(note: NOTE).exists?
      return say("El conteo del domingo ya estaba aplicado, nada que hacer")
    end

    apply(SUNDAY, NOTE)
    apply(CHAIS, CHAI_NOTE)
    tonic_from_sunday
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  # Agua tónica (Diego): conteo del domingo (12) menos lo que salió después
  # (ventas ya en piezas por #41, entradas, mermas), sin usar conteos de la semana.
  def tonic_from_sunday
    tonic = Ingredient.find_by(external_id: "AGU-02")
    return say("No existe AGU-02, se salta") unless tonic
    moved = tonic.inventory_movements.where("created_at > ?", SUNDAY_CLOSE).where.not(kind: "ajuste").sum(:quantity).to_d
    delta = 12 + moved - tonic.stock.to_d
    return say("AGU-02 Agua tónica ya está en #{tonic.stock.to_f}") if delta.zero?
    before = tonic.stock.to_f
    tonic.apply_movement!(delta, kind: "ajuste", note: NOTE)
    say "AGU-02 Agua tónica: #{before} → #{tonic.reload.stock.to_f} (12 del domingo #{moved.to_f} después)"
  end

  def apply(list, note)
    list.each do |code, delta|
      ing = Ingredient.find_by(external_id: code)
      next say("No existe #{code}, se salta") unless ing
      if ing.inventory_movements.where(kind: "ajuste").where("note LIKE 'Conteo%'").where("created_at > ?", SUNDAY_CLOSE).exists?
        next say("#{code} #{ing.name}: ya se contó después del domingo, se salta")
      end
      before = ing.stock.to_f
      ing.apply_movement!(delta.to_d, kind: "ajuste", note: note)
      say "#{code} #{ing.name}: #{before} → #{ing.reload.stock.to_f} (#{delta.positive? ? '+' : ''}#{delta})"
    end
  end
end
