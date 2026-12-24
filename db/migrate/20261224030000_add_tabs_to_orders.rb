# Diego (23 dic): el cliente de una mesa puede abrir cuenta y pagar al final.
# tab = pedido con cuenta abierta. sent_at / prepared_at por línea: a barra solo
# va lo nuevo de la cuenta. service_mode = para aquí o para llevar.
# Solo agrega columnas; las ventas de antes quedan igual.
class AddTabsToOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :orders, :tab, :boolean, default: false, null: false
    add_column :orders, :service_mode, :string
    add_column :order_items, :sent_at, :datetime
    add_column :order_items, :prepared_at, :datetime
  end
end
