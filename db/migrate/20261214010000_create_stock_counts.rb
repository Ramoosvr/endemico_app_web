# Procesos › Almacén: conteo diario (lunes a sábado) e inventario completo (domingo).
# Solo agrega tablas y columnas; no toca ventas, pedidos ni cortes.
class CreateStockCounts < ActiveRecord::Migration[8.0]
  # Lista diaria que aprobó Diego (13 dic 2026), en este orden.
  DAILY = %w[
    CAF-01 CAF-02 CAF-03 CAF-04
    LEC-02 LEC-01 LEC-04 LEC-03 LEC-05
    TES-04 TES-06 TES-05 TES-11 JAR-01
    POL-11 POL-10 POS-08 POS-06 POS-07
    ADE-02 ADE-01 POS-212
    ALI-01 ALI-06 ALI-39 ALI-08
    DES-05 COM-03 DES-07 DES-09 DES-08 DES-06 DES-04 DES-02
    END-03 END-04 END-05 END-01 END-02 COM-02 COM-01
  ].freeze

  # Cómo se cuenta cada uno: envases (cerrados + el abierto por nivel),
  # bascula (cerrados + gramos/ml de lo abierto) o piezas.
  MODES = {
    "envases" => %w[LEC-02 LEC-01 LEC-04 LEC-03 LEC-05 TES-04 TES-06 TES-05 TES-11 JAR-01 POL-10],
    "bascula" => %w[CAF-01 CAF-02 CAF-03 CAF-04 POL-11 POS-08 POS-06 POS-07 ADE-02 ADE-01 POS-212 ALI-01 ALI-06 ALI-39 ALI-08],
    "piezas"  => %w[DES-05 COM-03 DES-07 DES-09 DES-08 DES-06 DES-04 DES-02 END-03 END-04 END-05 END-01 END-02 COM-02 COM-01]
  }.freeze

  # Tolerancias de Diego: leche 500 ml, jarabes 100 ml, café 100 g.
  TOLERANCE_BY_SECTION = {
    "LECHES Y LÁCTEOS" => 500, "JARABES" => 100, "CAFÉ" => 100,
    "POLVOS, SALSAS Y MEZCLADORES" => 60, "ADEREZOS" => 30, "ALIMENTOS" => 30
  }.freeze

  def up
    add_column :ingredients, :daily_count, :boolean, default: false, null: false
    add_column :ingredients, :daily_count_position, :integer, default: 0, null: false
    add_column :ingredients, :count_mode, :string
    add_column :ingredients, :count_unit_size, :decimal, precision: 12, scale: 3
    add_column :ingredients, :count_tolerance, :decimal, precision: 12, scale: 3

    create_table :stock_counts do |t|
      t.date :day, null: false
      t.string :kind, null: false                      # diario | completo
      t.string :status, null: false, default: "abierto" # abierto | cerrado
      t.references :barista, foreign_key: { to_table: :baristas }
      t.references :user, foreign_key: true
      t.references :closed_by, foreign_key: { to_table: :users }
      t.datetime :closed_at
      t.integer :items_total, default: 0, null: false
      t.decimal :merma_value, precision: 12, scale: 2, default: 0, null: false
      t.timestamps
    end
    add_index :stock_counts, [ :day, :kind ], unique: true

    create_table :stock_count_lines do |t|
      t.references :stock_count, null: false, foreign_key: true
      t.references :ingredient, null: false, foreign_key: true
      t.references :barista, foreign_key: { to_table: :baristas }
      t.references :user, foreign_key: true
      t.decimal :system_qty, precision: 12, scale: 3, null: false  # lo que decía el POS al contar ese insumo
      t.decimal :counted_qty, precision: 12, scale: 3, null: false
      t.boolean :confirmed, default: false, null: false            # tocó "Sí, hay eso"
      t.string :reason
      t.decimal :value, precision: 12, scale: 2                    # diferencia en pesos (negativo = falta)
      t.references :merma, foreign_key: true
      t.references :inventory_movement, foreign_key: true
      t.datetime :applied_at
      t.timestamps
    end
    add_index :stock_count_lines, [ :stock_count_id, :ingredient_id ], unique: true

    say_with_time "Lista diaria y forma de contar" do
      ing = Class.new(ActiveRecord::Base) { self.table_name = "ingredients" }
      DAILY.each_with_index do |code, i|
        ing.where(external_id: code).update_all(daily_count: true, daily_count_position: i + 1)
      end
      MODES.each { |mode, codes| ing.where(external_id: codes).update_all(count_mode: mode) }
      # Leche entera, almendra, soya, etc.: un envase = paquete ÷ piezas (1 L, 946 ml...).
      ing.where(count_mode: "envases").find_each do |r|
        size = r.package_size.to_d / [ r.package_count.to_d, 1 ].max
        r.update_columns(count_unit_size: size.positive? ? size.round(3) : nil)
      end
      # Bolsas de café, chai, cold brew: el paquete completo.
      ing.where(count_mode: "bascula").where.not(section: "ADEREZOS").find_each do |r|
        r.update_columns(count_unit_size: r.package_size.to_d.positive? ? r.package_size.to_d : nil)
      end
      # Aderezos: solo se pesa el recipiente (no vienen en paquetes cerrados).
      # Sobres: el POS los lleva en gramos; cada sobre pesa package_size (1 g, 3 g, 5 g).
      ing.where(external_id: %w[END-01 END-02 END-03 END-04 END-05]).find_each do |r|
        r.update_columns(count_unit_size: r.package_size.to_d.positive? ? r.package_size.to_d : 1)
      end
      TOLERANCE_BY_SECTION.each { |section, tol| ing.where(section: section).update_all(count_tolerance: tol) }
    end
  end

  def down
    drop_table :stock_count_lines
    drop_table :stock_counts
    remove_column :ingredients, :count_tolerance
    remove_column :ingredients, :count_unit_size
    remove_column :ingredients, :count_mode
    remove_column :ingredients, :daily_count_position
    remove_column :ingredients, :daily_count
  end
end
