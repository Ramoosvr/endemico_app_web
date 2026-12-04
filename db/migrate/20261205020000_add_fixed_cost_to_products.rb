# fixed_cost: lo que nos cuesta una pieza según la Matriz ("Costo Total" de
# la tarjeta, insumos + desechables) o un costo puesto a mano. Cuando está,
# manda sobre el costo calculado por receta y es lo que paga un barista.
#
# El pie: nos cuesta $65 y al público $95. Solo se toca si hay exactamente un
# producto activo que se llame "pie…" o "pay…"; si no, no se cambia nada.
class AddFixedCostToProducts < ActiveRecord::Migration[8.1]
  def up
    add_column :products, :fixed_cost, :decimal, precision: 10, scale: 2

    pies = select_rows(<<~SQL)
      SELECT id, name FROM products
      WHERE active = 1 AND (LOWER(TRIM(name)) = 'pie' OR LOWER(TRIM(name)) = 'pay'
                            OR LOWER(name) LIKE 'pie %' OR LOWER(name) LIKE 'pay %')
    SQL
    if pies.size == 1
      id, name = pies.first
      execute "UPDATE products SET fixed_cost = 65, cost = 65, price = 95 WHERE id = #{id.to_i}"
      say "Pie: #{name} (##{id}) costo $65, precio $95"
    else
      say "Pie: #{pies.size} productos coinciden (#{pies.map(&:last).join(', ')}); no se cambió ninguno"
    end
  end

  def down
    remove_column :products, :fixed_cost
  end
end
