# Descuento por producto en el pop-up del POS: 10, 15, 20, 30, 40, 50% o personalizado.
class AddDiscountPercentToOrderItems < ActiveRecord::Migration[8.1]
  def change
    add_column :order_items, :discount_percent, :decimal, precision: 5, scale: 2, default: 0, null: false
  end
end
