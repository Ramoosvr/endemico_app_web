# Pendientes del 29/11 (Diego):
# - "Café: Normal / Descafeinado" in every drink made with espresso. Normal is
#   preselected; Matriz maps the choice to the bean that gets deducted.
# - New products Smoothie Berries and Smoothie Tropical ($120, Fríos).
# - "Ciau" is spelled "CIAO".
# - The $1 "Prueba" product is hidden (never deleted: it may have sales).
# Only adds or updates rows; no sale, payment or stock is touched.
class AddDecafSmoothiesAndMenuFixes < ActiveRecord::Migration[8.1]
  COFFEE_GROUP = "Café".freeze
  # Cold Brew is made in batches beforehand, so it has no decaf option.
  COFFEE_DRINKS = [
    "Flat white", "Capuccino 12 oz", "Capuccino italiano 6 oz", "Cortado 4 oz",
    "Macchiato 4 oz", "Latte", "Caramel macchiato", "Moka", "Espresso",
    "Espresso doble", "Americano", "Long black 12 oz", "Dirty chai",
    "Iced americano 16 oz", "Iced latte 16 oz", "Iced caramel macchiato 16 oz",
    "Espresso tonic 16 oz", "Iced dirty chai 16 oz", "Iced moka 16 oz"
  ].freeze
  SMOOTHIES = [ "Smoothie Berries", "Smoothie Tropical" ].freeze
  SMOOTHIE_PRICE = 120
  # Product stock is a plain counter the other drinks keep at 999; 0 shows "Agotado".
  SMOOTHIE_STOCK = 999

  def up
    now = "CURRENT_TIMESTAMP"

    COFFEE_DRINKS.each do |name|
      select_values("SELECT id FROM products WHERE active = 1 AND LOWER(TRIM(name)) = #{quote(name.downcase)}").each do |pid|
        next if select_value("SELECT 1 FROM option_groups WHERE product_id = #{pid} AND name = #{quote(COFFEE_GROUP)} AND active = 1")

        execute <<~SQL
          INSERT INTO option_groups (product_id, name, required, selection_mode, position, active, created_at, updated_at)
          VALUES (#{pid}, #{quote(COFFEE_GROUP)}, 1, 'single', 5, 1, #{now}, #{now})
        SQL
        gid = select_value("SELECT MAX(id) FROM option_groups WHERE product_id = #{pid} AND name = #{quote(COFFEE_GROUP)}")
        [ [ "Normal", 1, 0 ], [ "Descafeinado", 0, 1 ] ].each do |choice, default, pos|
          execute <<~SQL
            INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
            VALUES (#{gid}, #{quote(choice)}, 0, #{default}, #{pos}, 1, 1, #{now}, #{now})
          SQL
        end
      end
    end

    SMOOTHIES.each do |name|
      next if select_value("SELECT 1 FROM products WHERE LOWER(TRIM(name)) = #{quote(name.downcase)}")

      execute <<~SQL
        INSERT INTO products (name, kind, subkind, cost, price, stock, featured, active, created_at, updated_at)
        VALUES (#{quote(name)}, 'bebida', 'frios', 0, #{SMOOTHIE_PRICE}, #{SMOOTHIE_STOCK}, 1, 1, #{now}, #{now})
      SQL
    end

    execute "UPDATE products SET name = 'CIAO', updated_at = #{now} WHERE name = 'Ciau'"
    execute "UPDATE products SET active = 0, updated_at = #{now} WHERE name = 'Prueba' AND price = 1"
  end

  def down
    now = "CURRENT_TIMESTAMP"
    execute "UPDATE products SET active = 1, updated_at = #{now} WHERE name = 'Prueba' AND price = 1"
    execute "UPDATE products SET name = 'Ciau', updated_at = #{now} WHERE name = 'CIAO'"

    # Anything already sold is only deactivated, never deleted.
    SMOOTHIES.each do |name|
      select_values("SELECT id FROM products WHERE name = #{quote(name)}").each do |pid|
        if select_value("SELECT 1 FROM order_items WHERE product_id = #{pid}")
          execute "UPDATE products SET active = 0 WHERE id = #{pid}"
        else
          execute "DELETE FROM recipe_lines WHERE product_id = #{pid}"
          execute "DELETE FROM products WHERE id = #{pid}"
        end
      end
    end

    group_ids = select_values("SELECT id FROM option_groups WHERE name = #{quote(COFFEE_GROUP)}")
    return if group_ids.empty?

    choice_ids = select_values("SELECT id FROM option_choices WHERE option_group_id IN (#{group_ids.join(',')})")
    used = choice_ids.any? && select_value("SELECT 1 FROM order_item_option_choices WHERE option_choice_id IN (#{choice_ids.join(',')})")
    if used
      execute "UPDATE option_groups SET active = 0 WHERE id IN (#{group_ids.join(',')})"
    else
      execute "DELETE FROM option_choice_ingredients WHERE option_choice_id IN (#{choice_ids.join(',')})" if choice_ids.any?
      execute "DELETE FROM option_choices WHERE option_group_id IN (#{group_ids.join(',')})"
      execute "DELETE FROM option_groups WHERE id IN (#{group_ids.join(',')})"
    end
  end
end
