# Diego (11/12): Matriz manda el catálogo de insumos y el POS el stock.
# - created_in_pos: el insumo se dio de alta en el POS (se manda a la hoja).
# - matriz_seen_at: última vez que la hoja trajo ese código.
class AddMatrizTrackingToIngredients < ActiveRecord::Migration[8.1]
  def up
    add_column :ingredients, :created_in_pos, :boolean, default: false, null: false
    add_column :ingredients, :matriz_seen_at, :datetime
    # Los "POS-<id>" se crearon en el POS (POS-211, POS-212, panes…).
    execute "UPDATE ingredients SET created_in_pos = 1 WHERE external_id = 'POS-' || id"
  end

  def down
    remove_column :ingredients, :matriz_seen_at
    remove_column :ingredients, :created_in_pos
  end
end
