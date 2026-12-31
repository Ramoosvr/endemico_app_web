class AddInvoicedAtToOrders < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :invoiced_at, :datetime
    add_index  :orders, :invoiced_at
  end
end
