# Diego (14 dic): el 14 dic se acabó el Yogurt Griego Kirkland (ALI-08) y los
# smoothies se hicieron con Yogurt oikos (ALI-43), que se dio de alta en
# Llegó mercancía hasta la noche. Por eso ALI-08 quedó en -133 g.
# Este cambio:
# - liga ALI-43 como marca alterna de ALI-08 (desde ahora se gasta primero);
# - pasa a ALI-43 la parte de cada venta del 14 dic que dejó a ALI-08 abajo
#   de 0 (+ a ALI-08, - a ALI-43), como movimientos de esa misma venta, para
#   que Ganancias use el costo del oikos.
# No toca ventas ni borra nada. Si ya corrió, no hace nada.
class LinkOikosYogurtToKirkland < ActiveRecord::Migration[8.1]
  NOTE = "Smoothie 14 dic hecho con Yogurt oikos (se acabó el Kirkland)".freeze

  def up
    # La columna alternate_of_id se acaba de crear en la migración anterior.
    Ingredient.reset_column_information
    main = Ingredient.find_by(external_id: "ALI-08", archived_at: nil)
    alt  = Ingredient.find_by(external_id: "ALI-43", archived_at: nil)
    return say("Falta ALI-08 o ALI-43, no se cambia nada") unless main && alt

    alt.update!(alternate_of: main) unless alt.alternate_of_id == main.id
    say "ALI-43 #{alt.name} (#{alt.brand}) es marca alterna de ALI-08 #{main.name} (#{main.brand})"

    return say("La corrección del 14 dic ya estaba") if InventoryMovement.exists?(note: NOTE)

    arrival = alt.inventory_movements.where(kind: "compra").where("quantity > 0").minimum(:created_at)
    # 14 dic en Mazatlán (UTC-7).
    day = Time.utc(2026, 12, 14, 7)..Time.utc(2026, 12, 15, 7)
    sales = main.inventory_movements.where(kind: "venta", created_at: day).where("quantity < 0 AND stock_after < 0")
    sales = sales.where("created_at < ?", arrival) if arrival
    sales.order(:id).each do |m|
      short = [ -m.quantity.to_d, -m.stock_after.to_d ].min
      next unless short.positive?
      opts = { kind: "venta", order: m.order, order_item: m.order_item, user: m.user, note: NOTE }
      main.apply_movement!(short, **opts)
      alt.apply_movement!(-short, **opts)
      say "Pedido ##{m.order_id}: #{short.to_s('F')} g de ALI-08 → ALI-43"
    end
  end

  def down
    Ingredient.where(external_id: "ALI-43").update_all(alternate_of_id: nil)
  end
end
