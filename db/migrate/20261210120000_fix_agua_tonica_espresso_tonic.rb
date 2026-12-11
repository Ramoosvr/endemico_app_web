# Agua tónica (Diego 2026-12-10): la receta del Espresso tonic decía 180 ml,
# pero el insumo se cuenta en piezas, así que cada bebida restaba 180 latas.
# - La receta queda en 1 pza (igual que el Recetario de Matriz ahora).
# - Cada venta que restó 180 queda en −1 (la nota guarda el valor original),
#   para que Ganancias cueste la lata y no 180.
# - Stock: las ventas malas que pasaron DESPUÉS del último conteo regresan
#   179 piezas cada una; las de antes ya las corrigió ese conteo.
# No borra nada ni toca ventas.
class FixAguaTonicaEspressoTonic < ActiveRecord::Migration[8.1]
  BAD = 180
  NOTE = "Corrección agua tónica: la receta restaba 180 pza por bebida".freeze

  def up
    tonic = Ingredient.find_by("LOWER(name) = ?", "agua tónica")
    return say("No existe Agua tónica, nada que hacer") unless tonic

    lines = RecipeLine.where(ingredient_id: tonic.id, quantity: BAD)
    say "Recetas corregidas a 1 pza: #{lines.count}"
    lines.update_all(quantity: 1, updated_at: Time.current)

    bad = tonic.inventory_movements.where(kind: "venta", quantity: -BAD).order(:id).to_a
    last_count = tonic.inventory_movements.where(kind: %w[ajuste carga_inicial]).where("note LIKE 'Conteo%'").maximum(:created_at)
    after = bad.count { |m| last_count.nil? || m.created_at > last_count }

    bad.each do |m|
      m.update_columns(quantity: -1, note: [ m.note.presence, "antes −#{BAD} pza (receta en ml)" ].compact.join(" · "))
    end
    say "Ventas corregidas a −1: #{bad.size} (después del último conteo: #{after})"

    if after.positive?
      tonic.apply_movement!((BAD - 1) * after, kind: "ajuste", note: "#{NOTE} (#{after} venta(s) después del último conteo)")
    end
    say "Stock de Agua tónica: #{tonic.reload.stock.to_f}"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
