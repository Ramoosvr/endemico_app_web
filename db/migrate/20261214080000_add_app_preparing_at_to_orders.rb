# Hora en que la barra pone un pedido de la app en "Preparando", para medir
# cuánto tarda en estar listo (Métricas › Tiempos).
class AddAppPreparingAtToOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :orders, :app_preparing_at, :datetime
  end
end
