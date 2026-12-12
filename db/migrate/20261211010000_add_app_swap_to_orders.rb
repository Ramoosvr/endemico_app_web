# "No se puede → ofrecer un cambio" en pedidos de la app. Solo agrega columnas.
class AddAppSwapToOrders < ActiveRecord::Migration[8.0]
  def change
    # id de la línea en la app (order_items.id de Supabase) para saber cuál se cambia.
    add_column :order_items, :app_item_id, :bigint
    change_table :orders, bulk: true do |t|
      # Lo que se ofreció cambiar: línea de la app, nombre, cantidad, precio y motivo.
      t.json     :app_swap
      # Hasta cuándo tiene el cliente para elegir (5 min); después se le devuelve el dinero.
      t.datetime :app_swap_deadline
    end
  end
end
