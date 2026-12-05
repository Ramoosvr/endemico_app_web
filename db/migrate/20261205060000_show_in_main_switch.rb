# "Se ve en main" pasa a ser solo featured (con un switch en Productos).
# Antes, si un tipo no tenía ninguno marcado, main mostraba todos: esos
# tipos quedan con todos sus productos activos marcados, así main se ve igual.
# El Agua mineral se activa y se marca para que salga en main.
class ShowInMainSwitch < ActiveRecord::Migration[8.1]
  def up
    %w[bebida comida postre].each do |kind|
      marked = select_value("SELECT COUNT(*) FROM products WHERE active = 1 AND featured = 1 AND kind = #{quote(kind)}").to_i
      next if marked.positive?
      execute "UPDATE products SET featured = 1 WHERE active = 1 AND kind = #{quote(kind)}"
      say "#{kind}: no tenía marcados; se marcaron todos los activos"
    end

    aguas = select_rows("SELECT id, name, active, featured FROM products WHERE LOWER(name) LIKE '%agua mineral%'")
    if aguas.empty?
      say "Agua mineral: no existe ningún producto con ese nombre"
    else
      aguas.each { |id, name, active, featured| say "Agua mineral: #{name} (##{id}) active=#{active} featured=#{featured} -> 1/1" }
      execute "UPDATE products SET active = 1, featured = 1 WHERE LOWER(name) LIKE '%agua mineral%'"
    end
  end

  def down; end
end
