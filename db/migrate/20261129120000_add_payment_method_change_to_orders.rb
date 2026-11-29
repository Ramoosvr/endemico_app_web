class AddPaymentMethodChangeToOrders < ActiveRecord::Migration[8.0]
  def change
    add_column :orders, :payment_method_original, :string
    add_column :orders, :payment_method_changed_at, :datetime
    add_reference :orders, :payment_method_changed_by_user, foreign_key: false, index: false
  end
end
