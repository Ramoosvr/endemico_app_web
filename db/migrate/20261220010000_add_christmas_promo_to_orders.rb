# Promociones navideñas: la promo que el cliente trae en su captura (una por
# ticket) y cuánto se descontó en cada línea. Solo agrega columnas.
class AddChristmasPromoToOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :orders, :promo, :string
    add_column :order_items, :promo_discount, :decimal, precision: 10, scale: 2, default: "0.0", null: false
    add_index :orders, :promo
  end
end
