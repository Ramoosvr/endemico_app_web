# A withdrawal comes out of the drawer ("caja", as until now) or out of the
# weekly envelopes ("sobres": a bank deposit, taking the week's money home).
class AddSourceToCashWithdrawals < ActiveRecord::Migration[8.1]
  def change
    add_column :cash_withdrawals, :source, :string, default: "caja", null: false
  end
end
