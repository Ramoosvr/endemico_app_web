class AddPaymentSplitsToOrders < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :payment_splits, :json
  end
end
