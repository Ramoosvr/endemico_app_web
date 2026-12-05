# Producto "Agua mineral" (San Pellegrino): bebida, Refrescos, $40 al
# público, en main. Al venderse descuenta 1 pieza del insumo EMB-02 "Agua
# Mineral" de Matriz; a barista le cuesta $23.71 (precio unitario en Matriz).
# Su stock de producto arranca igual que el de la Coca.
class CreateAguaMineralProduct < ActiveRecord::Migration[8.1]
  def up
    if select_value("SELECT id FROM products WHERE LOWER(TRIM(name)) = 'agua mineral'")
      say "Agua mineral ya existe; no se crea"
      return
    end

    stock = select_value("SELECT stock FROM products WHERE LOWER(TRIM(name)) = 'coca' LIMIT 1").to_i
    stock = 999 unless stock.positive?
    execute <<~SQL
      INSERT INTO products (name, kind, subkind, price, cost, fixed_cost, stock, featured, active, batch_production, created_at, updated_at)
      VALUES ('Agua mineral', 'bebida', 'refrescos', 40, 23.71, 23.71, #{stock}, 1, 1, 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    product_id = select_value("SELECT id FROM products WHERE name = 'Agua mineral' ORDER BY id DESC LIMIT 1")
    say "Agua mineral creada (##{product_id}), stock #{stock}"

    ingredient_id = select_value("SELECT id FROM ingredients WHERE external_id = 'EMB-02' OR LOWER(TRIM(name)) = 'agua mineral' ORDER BY (external_id = 'EMB-02') DESC LIMIT 1")
    if ingredient_id
      execute <<~SQL
        INSERT INTO recipe_lines (product_id, ingredient_id, quantity, position, created_at, updated_at)
        VALUES (#{product_id.to_i}, #{ingredient_id.to_i}, 1, 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      say "Receta: 1 pza del insumo ##{ingredient_id}"
    else
      say "No se encontró el insumo EMB-02; la venta no descontará stock hasta agregarlo en Equivalencias"
    end
  end

  def down
    id = select_value("SELECT id FROM products WHERE name = 'Agua mineral' ORDER BY id DESC LIMIT 1")
    return unless id
    execute "DELETE FROM recipe_lines WHERE product_id = #{id.to_i}"
    execute "DELETE FROM products WHERE id = #{id.to_i} AND NOT EXISTS (SELECT 1 FROM order_items WHERE product_id = #{id.to_i})"
  end
end
