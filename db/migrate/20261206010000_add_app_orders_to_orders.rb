# Pedidos pagados en la app de clientes. Solo agrega columnas: ninguna venta
# pasada cambia (todas quedan como source "pos").
class AddAppOrdersToOrders < ActiveRecord::Migration[8.0]
  def change
    change_table :orders, bulk: true do |t|
      t.string  :source, null: false, default: "pos"
      t.string  :app_order_id
      t.integer :app_order_number
      t.string  :app_service_mode
      # received → preparing → ready → completed (o refunded)
      t.string  :app_status
      # Estado que falta avisarle a la app (si se cayó internet se reintenta).
      t.string  :app_status_pending
      # Lo que cobró la app menos lo que suma el POS con sus precios (0 = cuadra).
      t.decimal :app_price_diff, precision: 10, scale: 2
      t.datetime :app_ready_at
    end
    add_index :orders, :app_order_id, unique: true
    add_index :orders, [ :source, :app_status ]
  end
end
