# Options picked when preparing a batch besides the bread (Verduras: Lechuga,
# Jitomate), so the history shows them.
class AddExtraChoiceIdsToProductions < ActiveRecord::Migration[8.1]
  def change
    add_column :productions, :extra_choice_ids, :json
  end
end
