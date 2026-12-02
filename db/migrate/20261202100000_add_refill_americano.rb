# Diego (01/12): "Refill americano" a $40 en Café negro. Solo existe para
# americano y es un producto aparte (un toque, sin tamaños ni opciones) para
# que los reportes cuenten los refills. El café que descuenta se configura en
# Matriz → Equivalencias POS (fila "producto").
# Solo agrega una fila; no toca ventas, pagos ni inventario.
class AddRefillAmericano < ActiveRecord::Migration[8.1]
  NAME  = "Refill americano".freeze
  PRICE = 40
  # El stock de producto es un contador que las bebidas mantienen en 999; 0 = "Agotado".
  STOCK = 999

  def up
    return if select_value("SELECT 1 FROM products WHERE LOWER(TRIM(name)) = #{quote(NAME.downcase)}")

    execute <<~SQL
      INSERT INTO products (name, kind, subkind, cost, price, stock, featured, active, created_at, updated_at)
      VALUES (#{quote(NAME)}, 'bebida', 'cafe_negro', 0, #{PRICE}, #{STOCK}, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
  end

  def down
    # Si ya se vendió, solo se oculta; nunca se borra una venta.
    select_values("SELECT id FROM products WHERE name = #{quote(NAME)}").each do |pid|
      if select_value("SELECT 1 FROM order_items WHERE product_id = #{pid}")
        execute "UPDATE products SET active = 0 WHERE id = #{pid}"
      else
        execute "DELETE FROM recipe_lines WHERE product_id = #{pid}"
        execute "DELETE FROM products WHERE id = #{pid}"
      end
    end
  end
end
