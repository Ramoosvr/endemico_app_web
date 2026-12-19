# Devolución de un proveedor: nos regresa dinero de un pago (todo o una parte).
# returned_to dice a dónde entra: sobres, efectivo de caja, transferencia o tarjeta.
class CreateSupplierRefunds < ActiveRecord::Migration[8.1]
  def change
    create_table :supplier_refunds do |t|
      t.references :supplier_payment, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.decimal :amount, precision: 10, scale: 2, null: false
      t.string :returned_to, null: false
      t.date :envelope_week
      t.text :reason, null: false
      t.datetime :annulled_at
      t.integer :annulled_by_user_id
      t.text :annul_reason
      t.timestamps
    end
    add_index :supplier_refunds, :created_at
    add_index :supplier_refunds, :envelope_week
  end
end
