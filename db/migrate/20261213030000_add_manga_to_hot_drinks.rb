# Diego (12/12): la manga térmica (COM-03) es para todas las bebidas calientes.
# En Matriz todas las tarjetas calientes ya la traen, pero en el POS les faltaba
# a Espresso, Espresso doble, Cortado 4 oz y Macchiato 4 oz. Aquí se agrega una
# manga por tamaño a cada bebida caliente activa con vaso de caliente que no la
# tenga, y su costo sube lo que cuesta la manga (queda igual que el "Costo
# Total" de su tarjeta). El Refill americano no lleva vaso, así que no aplica.
# Solo agrega renglones de receta; no toca ventas, pagos ni inventario.
class AddMangaToHotDrinks < ActiveRecord::Migration[8.1]
  HOT_SUBKINDS = %w[cafe_negro cafe_con_leche chai_caliente tes].freeze
  HOT_CUPS = %w[DES-01 DES-02 DES-04 DES-06].freeze # vasos de 4, 8, 12 y 16 oz de caliente

  def up
    manga = select_one("SELECT id, cost_per_unit FROM ingredients WHERE external_id = 'COM-03' AND archived_at IS NULL")
    unless manga
      say "No existe COM-03 (Manga termica) en el POS, no se agrega"
      return
    end
    cups = select_values("SELECT id FROM ingredients WHERE external_id IN (#{HOT_CUPS.map { |c| quote(c) }.join(',')})")
    return if cups.empty?

    products = select_rows(<<~SQL)
      SELECT id, name FROM products
      WHERE kind = 'bebida' AND active = 1 AND subkind IN (#{HOT_SUBKINDS.map { |k| quote(k) }.join(',')})
    SQL
    products.each do |pid, name|
      cup_sizes = select_values("SELECT DISTINCT IFNULL(size, '') FROM recipe_lines WHERE product_id = #{pid} AND ingredient_id IN (#{cups.join(',')})")
      added = false
      cup_sizes.each do |size|
        size_sql = size.empty? ? "size IS NULL" : "size = #{quote(size)}"
        next if select_value("SELECT 1 FROM recipe_lines WHERE product_id = #{pid} AND ingredient_id = #{manga['id']} AND #{size_sql}")

        position = select_value("SELECT IFNULL(MAX(position), -1) + 1 FROM recipe_lines WHERE product_id = #{pid}")
        execute <<~SQL
          INSERT INTO recipe_lines (product_id, ingredient_id, quantity, slot, size, position, created_at, updated_at)
          VALUES (#{pid}, #{manga['id']}, 1, NULL, #{size.empty? ? 'NULL' : quote(size)}, #{position}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
        SQL
        added = true
      end
      next unless added

      # Sin tamaño: el costo del producto sube una manga. Con tamaño, cada
      # tamaño ya traía su manga y no entra aquí.
      unit = manga["cost_per_unit"].to_f
      execute "UPDATE products SET cost = ROUND(cost + #{unit}, 2), " \
              "fixed_cost = CASE WHEN fixed_cost IS NULL THEN NULL ELSE ROUND(fixed_cost + #{unit}, 2) END " \
              "WHERE id = #{pid}"
      say "#{name}: se agregó manga térmica"
    end
  end

  def down
    # No se quita: Matriz trae la manga en todas las tarjetas calientes y
    # "Actualizar recetas" la volvería a poner.
  end
end
