class AddInitialStockToIngredients < ActiveRecord::Migration[8.0]
  def change
    add_column :ingredients, :initial_stock, :decimal, precision: 12, scale: 3, default: 0, null: false
  end
end
