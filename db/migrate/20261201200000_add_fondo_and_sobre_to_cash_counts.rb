class AddFondoAndSobreToCashCounts < ActiveRecord::Migration[8.0]
  def change
    add_column :cash_counts, :cash_fondo, :decimal, precision: 10, scale: 2
    add_column :cash_counts, :cash_sobre, :decimal, precision: 10, scale: 2
  end
end
