# Cash put into the drawer that isn't a sale (cambio, fondo extra, etc.).
# Like withdrawals, mistakes are annulled, never deleted.
class CreateCashDeposits < ActiveRecord::Migration[8.1]
  def change
    create_table :cash_deposits do |t|
      t.references :user, null: false, foreign_key: true
      t.decimal :amount, precision: 10, scale: 2, null: false
      t.string :reason
      t.datetime :annulled_at
      t.references :annulled_by_user, foreign_key: { to_table: :users }, null: true
      t.string :annul_reason
      t.timestamps
    end
  end
end
