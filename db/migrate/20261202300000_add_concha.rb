# Jorge (02/12): "Concha" en Postres. Cuesta $30 y se vende en $45.
# Igual que los demás postres: subkind "otro", destacada, stock contador 999.
# El insumo que descuenta se configura en Matriz → Equivalencias POS.
# Solo agrega una fila; no toca ventas, pagos ni inventario.
class AddConcha < ActiveRecord::Migration[8.1]
  NAME  = "Concha".freeze
  COST  = 30
  PRICE = 45
  # El stock de producto es un contador que se mantiene en 999; 0 = "Agotado".
  STOCK = 999

  def up
    return if select_value("SELECT 1 FROM products WHERE LOWER(TRIM(name)) = #{quote(NAME.downcase)}")

    execute <<~SQL
      INSERT INTO products (name, kind, subkind, cost, price, stock, featured, active, created_at, updated_at)
      VALUES (#{quote(NAME)}, 'postre', 'otro', #{COST}, #{PRICE}, #{STOCK}, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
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
