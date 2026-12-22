# Diego (22 dic): el total de merma mezcla merma real, errores de conteo y
# cortesías. Cada merma lleva ahora qué fue de verdad (vacío = según su motivo),
# y merma_corrections guarda lo que se perdió y no quedó registrado como merma.
# No cambia ninguna merma, valor ni stock de antes.
class AddVerdictToMermas < ActiveRecord::Migration[8.1]
  # Revisión del 21 y 22 de diciembre, merma por merma (ids de live).
  LAST_REVIEWED = Time.utc(2026, 12, 21, 21, 18)
  REVIEWED = {
    "real" => [ 1, 2, 17, 18, 19, 21, 22, 23, 24, 27, 28, 30, 31, 33, 38, 41, 48, 58, 59, 60, 61, 65, 66, 67, 68, 69,
                71, 73, 74, 83, 84, 85, 86, 87, 88 ],
    "sin_explicar" => [ 25, 26, 32, 34, 35, 40, 42, 43, 44, 45, 46, 47, 54, 57, 63, 76, 77, 78, 79, 82, 90, 92, 100,
                        102, 103, 104, 105, 106, 107, 109 ],
    "registro" => [ 29, 36, 37, 39, 49, 50, 51, 52, 53, 55, 56, 62, 72, 75, 80, 81, 89, 91, 93, 94, 95, 96, 97, 98,
                    99, 101, 108 ],
    "cortesia" => [ 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 20, 70 ]
  }.freeze
  # [código del insumo, día, pesos, por qué]
  CORRECTIONS = [
    [ "POS-03", "2026-12-05", 325.00, "5 pies quemados que se guardaron en $0" ],
    [ "LEC-02", "2026-12-10", 567.49, "Faltaron 23.9 L y se guardaron como ajuste, no como merma" ],
    [ "POS-216", "2026-12-14", 91.50, "3 chocolatines que sí se perdieron" ],
    [ "LEC-02", "2026-12-17", 275.42, "Faltaron 11.6 L y se guardaron como ajuste, no como merma" ],
    [ "LEC-02", "2026-12-19", -238.79, "Sobraron 10 L de entera: se cobró entera y se sirvió deslactosada" ]
  ].freeze

  def up
    add_column :mermas, :verdict, :string
    add_reference :mermas, :verdict_by, foreign_key: { to_table: :users }
    create_table :merma_corrections do |t|
      t.references :ingredient, null: false, foreign_key: true
      t.date :day, null: false
      t.decimal :value, precision: 12, scale: 2, null: false
      t.string :note, null: false
      t.timestamps
    end
    add_index :merma_corrections, :day

    # Solo en la base que tiene esas mermas (en una nueva no hay nada que clasificar).
    chocolatin = select_value("SELECT id FROM ingredients WHERE name = 'Chocolatín'")
    return unless chocolatin && select_value("SELECT 1 FROM mermas WHERE id = 62 AND ingredient_id = #{chocolatin.to_i}")

    limit = quote(LAST_REVIEWED.to_fs(:db))
    REVIEWED.each do |verdict, ids|
      execute "UPDATE mermas SET verdict = #{quote(verdict)} WHERE id IN (#{ids.join(',')}) AND created_at <= #{limit}"
    end
    CORRECTIONS.each do |code, day, value, note|
      id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(code)}")
      next unless id
      execute <<~SQL.squish
        INSERT INTO merma_corrections (ingredient_id, day, value, note, created_at, updated_at)
        VALUES (#{id.to_i}, #{quote(day)}, #{value}, #{quote(note)}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    end
  end

  def down
    drop_table :merma_corrections
    remove_reference :mermas, :verdict_by, foreign_key: { to_table: :users }
    remove_column :mermas, :verdict
  end
end
