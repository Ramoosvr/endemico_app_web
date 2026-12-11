# Diego (10/12): los chais llevan 20 g en 12 oz caliente, 30 g en 16 oz
# caliente y 45 g en los fríos (Chai latte, Dirty chai, Iced Chai, Iced dirty
# chai). Desde el lunes ya se preparan así, pero el POS siguió descontando
# 30 g en todos hasta que se actualizaron las recetas.
#
# Para cada bebida de chai vendida después del cierre del domingo 6 dic que
# descontó 30 g por pieza, agrega un "ajuste" con la diferencia:
#   - 12 oz caliente: regresan 10 g por pieza.
#   - 16 oz caliente: nada.
#   - Fríos: se descuentan 15 g más por pieza.
# El chai es el que descontó la venta; las cortesías sin sabor (ya movidas por
# el PR #42) usan el sabor por omisión: Flamingo en calientes, Elephant en
# fríos. Se saltan los pedidos devueltos al stock y las ventas que ya
# descontaron con la receta nueva. Solo agrega movimientos; si ya corrió
# (existe la nota), no hace nada. Corre después del conteo del domingo (#44).
class RedeductChaiGramsSinceSunday < ActiveRecord::Migration[8.1]
  NOTE = "Chai: gramos nuevos (20/30/45 g) desde el domingo 6 dic".freeze
  SUNDAY_CLOSE = Time.utc(2026, 12, 7, 2, 0)
  OLD_GRAMS = 30
  CHAI_CODES = %w[POS-06 POS-07 POS-08].freeze
  FLAMINGO = "POS-06".freeze
  ELEPHANT = "POS-07".freeze
  PRODUCTS = [ "chai latte", "dirty chai", "iced chai", "iced dirty chai 16 oz" ].freeze

  def up
    return say("Los gramos de chai ya estaban corregidos, nada que hacer") if select_value("SELECT 1 FROM inventory_movements WHERE note = #{quote(NOTE)}")

    chai = select_rows("SELECT external_id, id, unit_cost FROM ingredients WHERE external_id IN (#{CHAI_CODES.map { |c| quote(c) }.join(", ")})")
             .to_h { |code, id, cost| [ code, { id: id, cost: cost } ] }
    return say("Faltan los chais POS-06/07/08, no se cambia nada") if chai.size < 3
    ids = chai.values.map { |c| c[:id] }

    items = select_rows(<<~SQL)
      SELECT oi.id, oi.order_id, oi.quantity, LOWER(TRIM(p.name)), o.payment_method
      FROM order_items oi
      JOIN orders o ON o.id = oi.order_id
      JOIN products p ON p.id = oi.product_id
      WHERE o.completed_at >= #{quote(SUNDAY_CLOSE)}
        AND LOWER(TRIM(p.name)) IN (#{PRODUCTS.map { |n| quote(n) }.join(", ")})
    SQL

    deltas = Hash.new(0)
    count = 0
    items.each do |item_id, order_id, qty, product, payment|
      qty = qty.to_i
      next if qty <= 0

      sale = select_one(<<~SQL)
        SELECT ingredient_id, quantity FROM inventory_movements
        WHERE order_item_id = #{item_id} AND kind = 'venta' AND ingredient_id IN (#{ids.join(", ")})
        ORDER BY id LIMIT 1
      SQL
      next unless sale
      # Solo las que descontaron con la receta vieja (30 g por pieza).
      next unless (-sale["quantity"].to_d - OLD_GRAMS * qty).abs < 0.01
      # Pedido devuelto al stock: el chai ya regresó.
      next if select_value("SELECT 1 FROM inventory_movements WHERE order_id = #{order_id} AND kind = 'devolucion' AND ingredient_id = #{sale["ingredient_id"]}")

      iced = product.start_with?("iced")
      size = select_value(<<~SQL).to_s.strip.downcase
        SELECT choice_name FROM order_item_option_choices
        WHERE order_item_id = #{item_id} AND LOWER(TRIM(option_group_name)) IN ('tamaño', 'tamano') LIMIT 1
      SQL
      per_piece = if iced then -15
      elsif size.start_with?("12") then 10
      else 0
      end
      next if per_piece.zero?

      ing_id = sale["ingredient_id"]
      no_flavor = !select_value("SELECT 1 FROM order_item_option_choices WHERE order_item_id = #{item_id} AND LOWER(TRIM(option_group_name)) = 'sabor'")
      if payment == "cortesía" && no_flavor
        ing_id = chai[iced ? ELEPHANT : FLAMINGO][:id]
      end

      deltas[ing_id] += per_piece * qty
      count += 1
    end

    say "#{count} bebidas de chai a corregir"
    deltas.each do |ing_id, delta|
      next if delta.zero?
      cost = chai.values.find { |c| c[:id] == ing_id }[:cost]
      execute "UPDATE ingredients SET stock = stock + #{delta}, updated_at = CURRENT_TIMESTAMP WHERE id = #{ing_id}"
      stock_after = select_value("SELECT stock FROM ingredients WHERE id = #{ing_id}")
      execute <<~SQL
        INSERT INTO inventory_movements (ingredient_id, kind, quantity, stock_after, unit_cost, note, created_at, updated_at)
        VALUES (#{ing_id}, 'ajuste', #{delta}, #{stock_after}, #{cost.nil? ? "NULL" : cost}, #{quote(NOTE)}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      say "  ingrediente #{ing_id}: #{delta.positive? ? "+" : ""}#{delta} g"
    end
  end

  # Los movimientos quedan en el historial; no se regresan solos.
  def down; end
end
