# Where the cash comes from: "externo" (new money) or "sobres" (moved from
# the weekly envelopes into the drawer).
class AddSourceToCashDeposits < ActiveRecord::Migration[8.1]
  def change
    add_column :cash_deposits, :source, :string, default: "externo", null: false
  end
end
