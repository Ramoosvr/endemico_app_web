# Diego (12/12): el Cold Brew también descuenta 1 popote (DES-08) por bebida.
# La tarjeta "Cold Brew 16oz" de Matriz ya trae "Popote 1 pza"; aquí se agrega
# la línea para que descuente desde el deploy, y su costo sube lo que cuesta el
# popote. Si su receta usa tamaños, va un popote por tamaño.
# Solo agrega un renglón de receta; no toca ventas, pagos ni inventario.
class AddPopoteToColdBrew < ActiveRecord::Migration[8.1]
  NAME = "Cold Brew".freeze

  def up
    pid = cold_brew_id
    popote = popote_row
    return say("No existe #{NAME} o el popote (DES-08) en el POS, no se agrega") unless pid && popote

    sizes = select_values("SELECT DISTINCT size FROM recipe_lines WHERE product_id = #{pid} AND size IS NOT NULL")
    sizes = [ nil ] if sizes.empty?
    added = false
    sizes.each do |size|
      size_sql = size ? "size = #{quote(size)}" : "size IS NULL"
      next if select_value("SELECT 1 FROM recipe_lines WHERE product_id = #{pid} AND ingredient_id = #{popote['id']} AND #{size_sql}")

      position = select_value("SELECT IFNULL(MAX(position), -1) + 1 FROM recipe_lines WHERE product_id = #{pid}")
      execute <<~SQL
        INSERT INTO recipe_lines (product_id, ingredient_id, quantity, slot, size, position, created_at, updated_at)
        VALUES (#{pid}, #{popote['id']}, 1, NULL, #{size ? quote(size) : 'NULL'}, #{position}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
      added = true
    end
    change_cost(pid, popote["cost_per_unit"].to_f) if added
  end

  def down
    pid = cold_brew_id
    popote = popote_row
    return unless pid && popote

    removed = select_value("SELECT COUNT(*) FROM recipe_lines WHERE product_id = #{pid} AND ingredient_id = #{popote['id']}").to_i
    return if removed.zero?

    execute "DELETE FROM recipe_lines WHERE product_id = #{pid} AND ingredient_id = #{popote['id']}"
    change_cost(pid, -popote["cost_per_unit"].to_f)
  end

  private

  def cold_brew_id
    select_value("SELECT id FROM products WHERE LOWER(TRIM(name)) = #{quote(NAME.downcase)} AND kind = 'bebida'")
  end

  def popote_row
    select_one("SELECT id, cost_per_unit FROM ingredients WHERE external_id = 'DES-08' AND archived_at IS NULL")
  end

  def change_cost(pid, delta)
    execute "UPDATE products SET cost = ROUND(cost + #{delta}, 2), " \
            "fixed_cost = CASE WHEN fixed_cost IS NULL THEN NULL ELSE ROUND(fixed_cost + #{delta}, 2) END " \
            "WHERE id = #{pid}"
  end
end
