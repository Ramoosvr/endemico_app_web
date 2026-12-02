# Pedido del 1/12 (Diego): in the Sandwich "Aderezo" the customer can pick up
# to 3 spreads. The first one is included; each extra one costs +$10. Every
# spread picked still deducts its own 20 g (the recipe "Aderezo" slot).
#
# Adds three settings to option groups for "elegir varias" groups:
#   max_choices        - most picks allowed (blank = no limit)
#   included_choices   - picks included in the price
#   extra_choice_price - price of each pick after the included ones
# Existing groups keep 0/blank, so nothing else changes. Only the Sandwich
# "Aderezo" group is updated; no sale, payment or stock is touched.
class AddMultiSpreadToSandwich < ActiveRecord::Migration[8.1]
  GROUP = "Aderezo".freeze

  def up
    add_column :option_groups, :max_choices, :integer
    add_column :option_groups, :included_choices, :integer, default: 0, null: false
    add_column :option_groups, :extra_choice_price, :decimal, precision: 10, scale: 2, default: "0.0", null: false

    execute <<~SQL
      UPDATE option_groups
      SET selection_mode = 'multiple', max_choices = 3, included_choices = 1,
          extra_choice_price = 10, updated_at = CURRENT_TIMESTAMP
      WHERE name = #{quote(GROUP)} AND active = 1
        AND product_id IN (SELECT id FROM products WHERE LOWER(TRIM(name)) = 'sandwich')
    SQL
  end

  def down
    execute <<~SQL
      UPDATE option_groups SET selection_mode = 'single', updated_at = CURRENT_TIMESTAMP
      WHERE name = #{quote(GROUP)}
        AND product_id IN (SELECT id FROM products WHERE LOWER(TRIM(name)) = 'sandwich')
    SQL
    remove_column :option_groups, :extra_choice_price
    remove_column :option_groups, :included_choices
    remove_column :option_groups, :max_choices
  end
end
