class AddUsdCashToCashCounts < ActiveRecord::Migration[8.0]
  def change
    [ 1, 5, 10, 20, 50, 100 ].each do |d|
      add_column :cash_counts, :"usd#{d}", :integer, default: 0, null: false
    end
    add_column :cash_counts, :total_usd, :decimal, precision: 10, scale: 2, default: 0, null: false
  end
end
