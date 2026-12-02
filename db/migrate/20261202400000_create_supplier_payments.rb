class CreateSupplierPayments < ActiveRecord::Migration[8.1]
  def change
    create_table :supplier_payments do |t|
      t.references :user, null: false, foreign_key: true
      t.decimal :amount, precision: 10, scale: 2, null: false
      t.string :description, null: false
      t.timestamps
    end
    add_index :supplier_payments, :created_at
  end
end
