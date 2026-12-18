# Diego (17/dic): la leche ya no viene preseleccionada en ninguna bebida.
# Con "Entera" marcada de fábrica, cuando el barista servía deslactosada y no
# cambiaba la opción, el POS cobraba y descontaba Leche entera (LEC-01) en vez
# de Deslactosada light (LEC-02): el 13–17 dic faltaron 11.6 l de deslactosada.
#
# En todos los grupos "Leche": ninguna opción queda marcada y preselect_first
# se apaga, así el pop-up abre sin leche elegida y el POS no deja agregar la
# bebida hasta que el barista escoja una (como el Aderezo del Sandwich).
# Solo cambia esas dos banderas; no toca ventas, pagos, recetas ni inventario.
class MilkChoiceMustBePicked < ActiveRecord::Migration[8.1]
  def up
    gids = milk_group_ids
    return if gids.empty?

    execute "UPDATE option_choices SET default_selected = 0, updated_at = CURRENT_TIMESTAMP WHERE option_group_id IN (#{gids.join(',')}) AND default_selected = 1"
    execute "UPDATE option_groups SET preselect_first = 0, updated_at = CURRENT_TIMESTAMP WHERE id IN (#{gids.join(',')})"
  end

  # Regresa a como estaba: "Entera" marcada y preselect_first encendido.
  def down
    gids = milk_group_ids
    return if gids.empty?

    execute "UPDATE option_groups SET preselect_first = 1, updated_at = CURRENT_TIMESTAMP WHERE id IN (#{gids.join(',')})"
    execute "UPDATE option_choices SET default_selected = 1, updated_at = CURRENT_TIMESTAMP WHERE option_group_id IN (#{gids.join(',')}) AND LOWER(TRIM(name)) = 'entera'"
  end

  private

  def milk_group_ids
    select_values("SELECT id FROM option_groups WHERE LOWER(TRIM(name)) = 'leche'")
  end
end
