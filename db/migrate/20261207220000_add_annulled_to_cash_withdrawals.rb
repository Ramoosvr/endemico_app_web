# A withdrawal registered by mistake is annulled, never deleted: it stays
# in the history with who annulled it and why, and stops counting.
class AddAnnulledToCashWithdrawals < ActiveRecord::Migration[8.1]
  def change
    add_column :cash_withdrawals, :annulled_at, :datetime
    add_reference :cash_withdrawals, :annulled_by_user, foreign_key: { to_table: :users }, null: true
    add_column :cash_withdrawals, :annul_reason, :string
  end
end
