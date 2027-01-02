# Pagar a proveedores con dólares: cuántos billetes se dieron y a qué tipo de
# cambio. `amount` sigue en pesos. En los sobres se anota aparte de los pesos.
class AddUsdToSupplierPayments < ActiveRecord::Migration[8.0]
  def change
    add_column :supplier_payments, :usd_paid, :decimal, precision: 10, scale: 2
    add_column :supplier_payments, :usd_rate, :decimal, precision: 8, scale: 4
    add_column :envelope_draws, :usd_amount, :decimal, precision: 10, scale: 2, default: 0, null: false
  end
end
