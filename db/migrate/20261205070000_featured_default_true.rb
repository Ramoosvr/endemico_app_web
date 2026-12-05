# Los productos nuevos salen en main desde que se crean (switch "En main"
# encendido). Los que se crearon desde que existe el switch y quedaron
# apagados se encienden.
class FeaturedDefaultTrue < ActiveRecord::Migration[8.1]
  def up
    change_column_default :products, :featured, from: false, to: true
    rows = select_rows("SELECT id, name FROM products WHERE featured = 0 AND active = 1 AND created_at >= '2026-12-05 21:00:00'")
    rows.each { |id, name| say "En main: #{name} (##{id})" }
    execute "UPDATE products SET featured = 1 WHERE featured = 0 AND active = 1 AND created_at >= '2026-12-05 21:00:00'"
  end

  def down
    change_column_default :products, :featured, from: true, to: false
  end
end
