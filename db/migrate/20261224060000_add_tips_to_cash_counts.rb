# Diego (24 dic): en el cierre de mañana y de tarde se anota la propina que
# dejaron en tarjeta y en efectivo. Vacío = cortes de antes de esta regla.
class AddTipsToCashCounts < ActiveRecord::Migration[8.1]
  def change
    add_column :cash_counts, :tip_card, :decimal, precision: 10, scale: 2
    add_column :cash_counts, :tip_cash, :decimal, precision: 10, scale: 2
  end
end
