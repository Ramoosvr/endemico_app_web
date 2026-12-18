# Diego (18/dic): por el momento no se va a hacer Crema de ajo.
# - La opción "Crema de ajo" del Aderezo del Sandwich queda como no disponible
#   (la casilla "hay" del Backoffice), así los baristas no la pueden elegir.
# - El insumo queda en la pausa de ROZ ("por el momento ya no se pide"): no sale
#   en Remy, MiniGeorge, Edna ni ROZ. Al registrar una Preparación de Crema de
#   ajo regresa solo; la opción se vuelve a marcar "hay" en el Backoffice.
# No toca ventas, pagos, recetas ni inventario.
class PauseCremaDeAjo < ActiveRecord::Migration[8.1]
  def up
    ids = crema_ids
    return if ids.empty?

    execute "UPDATE option_choices SET available = 0, updated_at = CURRENT_TIMESTAMP WHERE #{choice_where(ids)}"
    Roz.pause!(ids)
  end

  def down
    ids = crema_ids
    return if ids.empty?

    execute "UPDATE option_choices SET available = 1, updated_at = CURRENT_TIMESTAMP WHERE #{choice_where(ids)}"
    ids.each { |id| Roz.unpause!(id) }
  end

  private

  def crema_ids
    select_values("SELECT id FROM ingredients WHERE archived_at IS NULL AND LOWER(TRIM(name)) = 'crema de ajo'").map(&:to_i)
  end

  def choice_where(ids)
    "active = 1 AND (ingredient_id IN (#{ids.join(',')}) OR LOWER(TRIM(name)) = 'crema de ajo')"
  end
end
