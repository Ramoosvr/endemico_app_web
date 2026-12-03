class AddStockCountsToCashCounts < ActiveRecord::Migration[8.1]
  def change
    # Conteo físico al cierre: [{ code, name, system, counted }].
    add_column :cash_counts, :stock_counts, :json
  end
end
