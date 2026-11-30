# Pedido del 30/11 (Diego): the Sandwich recipe stays the same, the customer
# picks the bread: Baguette, Bagel or Pan de masa madre. Required, nothing
# preselected (like "Aderezo"), no extra charge. Matriz maps each choice to
# the bread insumo that gets deducted.
# The $115 "Bagel" product is hidden: a bagel is now a Sandwich with Bagel
# bread. It is never deleted, so its past sales stay in the reports.
# Only adds rows (and shows "Pan" before "Aderezo"); no sale, payment or
# stock is touched.
class AddSandwichBreadOption < ActiveRecord::Migration[8.1]
  GROUP = "Pan".freeze
  CHOICES = [ "Baguette", "Bagel", "Pan de masa madre" ].freeze

  def up
    now = "CURRENT_TIMESTAMP"
    select_values("SELECT id FROM products WHERE active = 1 AND LOWER(TRIM(name)) = 'sandwich'").each do |pid|
      next if select_value("SELECT 1 FROM option_groups WHERE product_id = #{pid} AND name = #{quote(GROUP)} AND active = 1")

      execute "UPDATE option_groups SET position = position + 1, updated_at = #{now} WHERE product_id = #{pid}"
      execute <<~SQL
        INSERT INTO option_groups (product_id, name, required, selection_mode, position, active, preselect_first, created_at, updated_at)
        VALUES (#{pid}, #{quote(GROUP)}, 1, 'single', 0, 1, 0, #{now}, #{now})
      SQL
      gid = select_value("SELECT MAX(id) FROM option_groups WHERE product_id = #{pid} AND name = #{quote(GROUP)}")
      CHOICES.each_with_index do |choice, pos|
        execute <<~SQL
          INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
          VALUES (#{gid}, #{quote(choice)}, 0, 0, #{pos}, 1, 1, #{now}, #{now})
        SQL
      end
    end

    execute "UPDATE products SET active = 0, updated_at = #{now} WHERE active = 1 AND LOWER(TRIM(name)) = 'bagel'"
  end

  def down
    execute "UPDATE products SET active = 1, updated_at = CURRENT_TIMESTAMP WHERE active = 0 AND LOWER(TRIM(name)) = 'bagel'"
    group_ids = select_values(<<~SQL)
      SELECT g.id FROM option_groups g JOIN products p ON p.id = g.product_id
      WHERE g.name = #{quote(GROUP)} AND LOWER(TRIM(p.name)) = 'sandwich'
    SQL
    return if group_ids.empty?

    choice_ids = select_values("SELECT id FROM option_choices WHERE option_group_id IN (#{group_ids.join(',')})")
    used = choice_ids.any? && select_value("SELECT 1 FROM order_item_option_choices WHERE option_choice_id IN (#{choice_ids.join(',')})")
    # Anything already sold is only deactivated, never deleted.
    if used
      execute "UPDATE option_groups SET active = 0 WHERE id IN (#{group_ids.join(',')})"
    else
      execute "DELETE FROM option_choice_ingredients WHERE option_choice_id IN (#{choice_ids.join(',')})" if choice_ids.any?
      execute "DELETE FROM option_choices WHERE option_group_id IN (#{group_ids.join(',')})"
      execute "DELETE FROM option_groups WHERE id IN (#{group_ids.join(',')})"
    end
  end
end
