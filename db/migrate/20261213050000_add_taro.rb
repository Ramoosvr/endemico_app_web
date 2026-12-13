# Diego (12/12): agregar al POS el Taro de las tarjetas nuevas de Matriz.
# - "Taro caliente" (Tés y tisanas): 12 oz $125 / 16 oz $135. Tarjetas
#   "Taro Caliente 12oz" y "Taro Caliente 16oz": 3.5 g de Té Taro Ube (TES-18),
#   leche 210/260 ml, vaso y tapa de caliente del tamaño, manga.
# - "Taro helado" (Tés y tisanas): 16 oz $135. Tarjeta "Taro Helado 16oz":
#   3.5 g de taro, 200 ml de leche, 200 g de hielo, vaso curvo, tapa boquilla, popote.
# Los dos dejan elegir la leche como el Latte, Endulzante y Proteína extra
# (+$50) como el Iced matcha latte.
# Las recetas también se cargan aquí para que descuenten desde la primera venta;
# "Actualizar recetas" las reescribe igual.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddTaro < ActiveRecord::Migration[8.1]
  STOCK = 999 # contador de bebidas; 0 = "Agotado"

  MILKS = [
    [ "Entera", 0, "LEC-01" ], [ "Deslactosada light", 0, "LEC-02" ], [ "Almendra", 10, "LEC-04" ],
    [ "Coco", 10, "ALI-37" ], [ "Avena", 10, "LEC-03" ], [ "Soya", 10, "LEC-05" ]
  ].freeze

  SWEETENERS = [ "Sin endulzante", "Azúcar", "Splenda", "Stevia", "Mascabado" ].freeze

  # recipe: [insumo (COD), cantidad, grupo que lo reemplaza, tamaño]
  PRODUCTS = [
    { name: "Taro caliente", price: 125, cost: 22.66,
      sizes: [ [ "12 oz", 0 ], [ "16 oz", 10 ] ],
      recipe: [ [ "TES-18", 3.5, nil, "12 oz" ], [ "LEC-01", 210, "Leche", "12 oz" ], [ "DES-04", 1, nil, "12 oz" ],
                [ "DES-05", 1, nil, "12 oz" ], [ "COM-03", 1, nil, "12 oz" ],
                [ "TES-18", 3.5, nil, "16 oz" ], [ "LEC-01", 260, "Leche", "16 oz" ], [ "DES-06", 1, nil, "16 oz" ],
                [ "DES-05", 1, nil, "16 oz" ], [ "COM-03", 1, nil, "16 oz" ] ] },
    { name: "Taro helado", price: 135, cost: 22.29,
      recipe: [ [ "TES-18", 3.5, nil ], [ "LEC-01", 200, "Leche" ], [ "AGU-03", 200, nil ],
                [ "DES-07", 1, nil ], [ "DES-09", 1, nil ], [ "DES-08", 1, nil ] ] }
  ].freeze

  def up
    PRODUCTS.each do |spec|
      next if select_value("SELECT 1 FROM products WHERE LOWER(TRIM(name)) = #{quote(spec[:name].downcase)}")

      pid = insert(<<~SQL)
        INSERT INTO products (name, kind, subkind, cost, fixed_cost, price, stock, featured, active, created_at, updated_at)
        VALUES (#{quote(spec[:name])}, 'bebida', 'tes', #{spec[:cost]}, #{spec[:cost]},
                #{spec[:price]}, #{STOCK}, 1, 1, #{now}, #{now})
      SQL

      group(pid, "Tamaño", 0, choices: spec[:sizes].map { |n, extra| [ n, extra, nil ] }) if spec[:sizes]
      group(pid, "Leche", 20, choices: MILKS)
      group(pid, "Endulzante", 30, choices: SWEETENERS.map { |n| [ n, 0, nil ] })
      protein(pid)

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

  # Igual que en el Iced matcha latte: opcional, +$50, descuenta 33 g de proteína.
  def protein(pid)
    gid = insert(<<~SQL)
      INSERT INTO option_groups (product_id, name, required, selection_mode, position, preselect_first, active, created_at, updated_at)
      VALUES (#{pid}, 'Proteína extra', 0, 'single', 45, 0, 1, #{now}, #{now})
    SQL
    [ [ "Vainilla", "POL-12" ], [ "Chocolate", "POL-13" ] ].each_with_index do |(cname, cod), i|
      cid = insert(<<~SQL)
        INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, active, available, created_at, updated_at)
        VALUES (#{gid}, #{quote(cname)}, 50, 0, #{i}, 1, 1, #{now}, #{now})
      SQL
      iid = ingredient_id(cod) or next
      execute <<~SQL
        INSERT INTO option_choice_ingredients (option_choice_id, ingredient_id, quantity_per_unit, created_at, updated_at)
        VALUES (#{cid}, #{iid}, 33, #{now}, #{now})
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
