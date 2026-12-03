class AddStaffToOrders < ActiveRecord::Migration[8.1]
  def change
    # Pedido de barista: se cobra a precio de costo (sección "baristas").
    add_column :orders, :staff, :boolean, default: false, null: false
  end
end
