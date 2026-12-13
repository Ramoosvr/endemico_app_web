# Diego (12/12): el pan dulce se renueva mínimo cada 3 días. Si pasan 3 días
# sin que llegue pan nuevo (Llegó mercancía), sale en "Por comprar" como
# "Renovar" aunque todavía queden piezas. Al llegar pan nuevo, el barista
# dice si lo que quedaba va a merma. Solo agrega una columna; no toca stock
# ni ventas.
class AddRenewEveryDaysToIngredients < ActiveRecord::Migration[8.1]
  PAN_DULCE = %w[POS-213 POS-214 POS-215 POS-216 POS-217].freeze # Concha, Oreja, Strudel, Chocolatín, Tarta

  def up
    add_column :ingredients, :renew_every_days, :integer unless column_exists?(:ingredients, :renew_every_days)
    codes = PAN_DULCE.map { |c| quote(c) }.join(", ")
    execute "UPDATE ingredients SET renew_every_days = 3 WHERE external_id IN (#{codes}) AND archived_at IS NULL"
  end

  def down
    remove_column :ingredients, :renew_every_days
  end
end
