# Sellos y cafés gratis de la app en la caja. Solo agrega columnas.
class AddAppLoyaltyToOrders < ActiveRecord::Migration[8.0]
  def change
    change_table :orders, bulk: true do |t|
      # Lo que escaneó o escribió el barista: "ENDEMICO:ABCD2345" o el teléfono.
      t.string  :loyalty_code
      t.string  :loyalty_name
      t.boolean :loyalty_by_qr, null: false, default: false
      # Sellos, premios y regalos del cliente cuando se identificó (para mostrarlos en caja).
      t.json    :loyalty_snapshot
      # nil = sin cliente · pending = falta avisarle a la app · done · refund_pending
      t.string  :loyalty_status
    end
    # "stamps" = café gratis por sellos · "gift:<id>" = café regalado
    add_column :order_items, :reward, :string
    add_index :orders, :loyalty_status
  end
end
