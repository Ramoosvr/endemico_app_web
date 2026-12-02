class AddSupplierAndMethodToSupplierPayments < ActiveRecord::Migration[8.1]
  def change
    add_column :supplier_payments, :supplier, :string
    add_column :supplier_payments, :paid_with, :string
    add_index :supplier_payments, :supplier
  end
end
