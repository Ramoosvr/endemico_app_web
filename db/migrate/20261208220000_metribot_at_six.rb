# metribot (daily stock estimate) goes out at 6:00, also when an hour was
# already saved in Ajustes.
class MetribotAtSix < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE settings SET value = '6', updated_at = CURRENT_TIMESTAMP WHERE key = 'daily_report_hour'"
  end

  def down; end
end
