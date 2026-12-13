# Diego (12/12): agregar al POS las tisanas y la sección nueva "Refreshers".
# Las recetas vienen de las tarjetas de Matriz y aquí se cargan también para
# que descuenten desde la primera venta ("Actualizar recetas" las reescribe igual):
# - "Tisana caliente" (Tés y tisanas): 12 oz $75 / 16 oz $85. Tarjetas
#   "Tisana Caliente 12oz" y "Tisana Caliente 16oz": 5.2 g de té, vaso y tapa
#   de caliente del tamaño, manga.
# - "Tisana helada" (Tés y tisanas): 16 oz $85. Tarjeta "Tisana Helada 16oz":
#   5.2 g de té, 200 g de hielo, vaso curvo, tapa boquilla, popote (sin manga:
#   la manga térmica es solo para bebidas calientes).
# - "Refresher" (Refreshers): 16 oz $90. Tarjeta "Refresher 16oz": igual que la
#   tisana helada pero con 1 Topo Chico (AGU-04) en vez de agua purificada.
# Los tres: Sabor obligatorio con los 9 tés (cada sabor descuenta su té en la
# línea "Sabor") y Endulzante. Sin proteína extra.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddTisanasAndRefreshers < ActiveRecord::Migration[8.1]
  STOCK = 999 # contador de bebidas; 0 = "Agotado"

  FLAVORS = [
    [ "Mandarina y Jengibre", "TES-01" ],
    [ "Black Cherry",         "TES-02" ],
    [ "Frutos Rojos",         "TES-03" ],
    [ "Blue Butterfly",       "TES-12" ],
    [ "Dulce Arándano",       "TES-13" ],
    [ "Litchi",               "TES-14" ],
    [ "Amaretto",             "TES-15" ],
    [ "Fresa Kiwi",           "TES-16" ],
    [ "Maracuyá",             "TES-17" ]
  ].freeze

  SWEETENERS = [ "Sin endulzante", "Azúcar", "Splenda", "Stevia", "Mascabado" ].freeze

  # recipe: [insumo (COD), cantidad, grupo que lo reemplaza, tamaño]
  PRODUCTS = [
    { name: "Tisana caliente", subkind: "tes", price: 75, cost: 18.64,
      sizes: [ [ "12 oz", 0 ], [ "16 oz", 10 ] ],
      recipe: [ [ "TES-01", 5.2, "Sabor", "12 oz" ], [ "DES-04", 1, nil, "12 oz" ], [ "DES-05", 1, nil, "12 oz" ],
                [ "COM-03", 1, nil, "12 oz" ],
                [ "TES-01", 5.2, "Sabor", "16 oz" ], [ "DES-06", 1, nil, "16 oz" ], [ "DES-05", 1, nil, "16 oz" ],
                [ "COM-03", 1, nil, "16 oz" ] ] },
    { name: "Tisana helada", subkind: "tes", price: 85, cost: 20.93,
      recipe: [ [ "TES-01", 5.2, "Sabor" ], [ "AGU-03", 200, nil ],
                [ "DES-07", 1, nil ], [ "DES-09", 1, nil ], [ "DES-08", 1, nil ] ] },
    { name: "Refresher", subkind: "refreshers", price: 90, cost: 31.88,
      recipe: [ [ "TES-01", 5.2, "Sabor" ], [ "AGU-04", 1, nil ], [ "AGU-03", 200, nil ],
                [ "DES-07", 1, nil ], [ "DES-09", 1, nil ], [ "DES-08", 1, nil ] ] }
  ].freeze

  def up
    PRODUCTS.each do |spec|
      next if select_value("SELECT 1 FROM products WHERE LOWER(TRIM(name)) = #{quote(spec[:name].downcase)}")

      pid = insert(<<~SQL)
        INSERT INTO products (name, kind, subkind, cost, fixed_cost, price, stock, featured, active, created_at, updated_at)
        VALUES (#{quote(spec[:name])}, 'bebida', #{quote(spec[:subkind])}, #{spec[:cost]}, #{spec[:cost]},
                #{spec[:price]}, #{STOCK}, 1, 1, #{now}, #{now})
      SQL

      group(pid, "Tamaño", 0, choices: spec[:sizes].map { |n, extra| [ n, extra, nil ] }) if spec[:sizes]
      group(pid, "Sabor", 10, required: true, preselect: false, choices: FLAVORS.map { |n, cod| [ n, 0, cod ] })
      group(pid, "Endulzante", 30, choices: SWEETENERS.map { |n| [ n, 0, nil ] })

      spec[:recipe].each_with_index do |(cod, qty, slot, size), i|
        iid = ingredient_id(cod)
        unless iid
          say "#{spec[:name]}: no existe #{cod} en el POS, se salta esa línea de la receta"
          next
        end
        execute <<~SQL
          INSERT INTO recipe_lines (product_id, ingredient_id, quantity, slot, size, position, created_at, updated_at)
          VALUES (#{pid}, #{iid}, #{qty}, #{slot ? quote(slot) : 'NULL'}, #{size ? quote(size) : 'NULL'}, #{i}, #{now}, #{now})
        SQL
      end
    end
  end

  def down
    # Si ya se vendió, solo se oculta; nunca se borra una venta.
    PRODUCTS.each do |spec|
      select_values("SELECT id FROM products WHERE name = #{quote(spec[:name])}").each do |pid|
        if select_value("SELECT 1 FROM order_items WHERE product_id = #{pid}")
          execute "UPDATE products SET active = 0 WHERE id = #{pid}"
          next
        end
        gids = select_values("SELECT id FROM option_groups WHERE product_id = #{pid}")
        if gids.any?
          execute "DELETE FROM option_choice_ingredients WHERE option_choice_id IN " \
                  "(SELECT id FROM option_choices WHERE option_group_id IN (#{gids.join(',')}))"
          execute "DELETE FROM option_choices WHERE option_group_id IN (#{gids.join(',')})"
          execute "DELETE FROM option_groups WHERE id IN (#{gids.join(',')})"
        end
        execute "DELETE FROM recipe_lines WHERE product_id = #{pid}"
        execute "DELETE FROM products WHERE id = #{pid}"
      end
    end
  end

  private

  def group(pid, name, position, choices:, required: true, preselect: true)
    gid = insert(<<~SQL)
      INSERT INTO option_groups (product_id, name, required, selection_mode, position, preselect_first, active, created_at, updated_at)
      VALUES (#{pid}, #{quote(name)}, #{required ? 1 : 0}, 'single', #{position}, #{preselect ? 1 : 0}, 1, #{now}, #{now})
    SQL
    choices.each_with_index do |(cname, extra, cod), i|
      iid = cod && ingredient_id(cod)
      execute <<~SQL
        INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, ingredient_id, active, available, created_at, updated_at)
        VALUES (#{gid}, #{quote(cname)}, #{extra}, #{preselect && i.zero? ? 1 : 0}, #{i}, #{iid || 'NULL'}, 1, 1, #{now}, #{now})
      SQL
    end
  end

  def ingredient_id(cod)
    select_value("SELECT id FROM ingredients WHERE external_id = #{quote(cod)} AND archived_at IS NULL")
  end

  def now
    "CURRENT_TIMESTAMP"
  end
end
