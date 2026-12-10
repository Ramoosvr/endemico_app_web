# Diego (10/12): la Matriz ya tiene los gramos nuevos de chai (20 g en 12 oz
# caliente, 30 g en 16 oz caliente, 45 g en Iced Chai e Iced dirty chai).
# Es lo mismo que presionar "Actualizar recetas": la siguiente sincronización
# de Matriz (cada minuto) manda las recetas al POS. No toca ventas ni stock.
class RequestRecipeRefreshForChaiGrams < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      INSERT INTO settings (key, value, created_at, updated_at)
      VALUES ('matriz_recetas_pedidas_at', #{quote(Time.current.iso8601)}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = CURRENT_TIMESTAMP
    SQL
  end

  def down; end
end
