# Diego (12/12): agregar el Frappé y el Matcha al POS.
# - "Frappé" (16 oz, $140) en la sección nueva "Frappés". Sabor obligatorio:
#   Original, Vainilla, Taro, Oreo, Caramelo o Chocolate; cada sabor descuenta
#   su base (POL-08, 07, 02, 03, 04, 05) en la línea "Base Sabor" de la receta.
# - "Iced matcha" e "Iced matcha latte" (16 oz, $135) en la sección nueva
#   "Tés y tisanas". El latte deja elegir la leche igual que el Iced latte.
# - Los tres llevan "Proteína extra" (+$50) como el Iced latte.
# - El costo de cada venta sale de lo que de verdad se descontó, así que cada
#   sabor de frappé cuesta según su base (taro $0.75/g, oreo $0.30/g, etc.).
# Las recetas vienen de Matriz (tarjetas "Frappe 16 oz", "Iced Matcha" e
# "Iced Matcha Latte"); aquí se cargan también para que descuenten desde la
# primera venta, y "Actualizar recetas" las vuelve a escribir igual.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddFrappeAndMatcha < ActiveRecord::Migration[8.1]
  STOCK = 999 # contador de bebidas; 0 = "Agotado"

  FLAVORS = [
    [ "Original",  "POL-08" ],
    [ "Vainilla",  "POL-07" ],
    [ "Taro",      "POL-02" ],
    [ "Oreo",      "POL-03" ],
    [ "Caramelo",  "POL-04" ],
    [ "Chocolate", "POL-05" ]
  ].freeze

  MILKS = [
    [ "Entera", 0, "LEC-01" ], [ "Deslactosada light", 0, "LEC-02" ], [ "Almendra", 10, "LEC-04" ],
    [ "Coco", 10, "ALI-37" ], [ "Avena", 10, "LEC-03" ], [ "Soya", 10, "LEC-05" ]
  ].freeze

  SWEETENERS = [ "Sin endulzante", "Azúcar", "Splenda", "Stevia", "Mascabado" ].freeze

  # [insumo (COD), cantidad, grupo que lo reemplaza]
  PRODUCTS = [
    { name: "Frappé", subkind: "frappes", price: 140, cost: 51.29,
      recipe: [ [ "CAF-01", 20, "Café" ], [ "AGU-03", 300, nil ], [ "POL-06", 5, nil ], [ "POL-08", 45, "Sabor" ],
                [ "DES-07", 1, nil ], [ "DES-09", 1, nil ], [ "DES-08", 1, nil ] ] },
    { name: "Iced matcha", subkind: "tes", price: 135, cost: 36.78,
      recipe: [ [ "POL-01", 3.5, nil ], [ "AGU-03", 200, nil ],
                [ "DES-07", 1, nil ], [ "DES-09", 1, nil ], [ "DES-08", 1, nil ] ] },
    { name: "Iced matcha latte", subkind: "tes", price: 135, cost: 40.84,
      recipe: [ [ "POL-01", 3.5, nil ], [ "LEC-01", 200, "Leche" ], [ "AGU-03", 200, nil ],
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

      if spec[:name] == "Frappé"
        group(pid, "Sabor", 10, required: true, preselect: false,
              choices: FLAVORS.map { |n, cod| [ n, 0, cod ] })
        group(pid, "Café", 20, choices: [ [ "Normal", 0, "CAF-01" ], [ "Descafeinado", 0, "CAF-02" ] ])
      end
      group(pid, "Leche", 20, choices: MILKS) if spec[:name] == "Iced matcha latte"
      group(pid, "Endulzante", 30, choices: SWEETENERS.map { |n| [ n, 0, nil ] })
      protein(pid)

      spec[:recipe].each_with_index do |(cod, qty, slot), i|
        iid = ingredient_id(cod) or next
        execute <<~SQL
          INSERT INTO recipe_lines (product_id, ingredient_id, quantity, slot, position, created_at, updated_at)
          VALUES (#{pid}, #{iid}, #{qty}, #{slot ? quote(slot) : 'NULL'}, #{i}, #{now}, #{now})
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
        else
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

  # Igual que en el Iced latte: opcional, +$50, descuenta 33 g de proteína.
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
