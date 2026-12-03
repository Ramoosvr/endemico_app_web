class AddCashSupplierPaymentsToCashCounts < ActiveRecord::Migration[8.1]
  def change
    # Cash taken from the drawer to pay suppliers during the shift, frozen
    # when the cierre is saved: venta efectivo − esto = fondo + sobre.
    add_column :cash_counts, :cash_supplier_payments, :decimal, precision: 10, scale: 2
  end
end
