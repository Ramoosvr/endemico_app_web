# Diego (23 dic): jarabes, leches y salsas se cuentan en mililitros, no por
# nivel (¼ ½ ¾): cerrados + los ml que quedan en el abierto. Solo cambia cómo
# se captura; no toca stock, conteos ya guardados ni ventas.
class CountOpenContainersInMl < ActiveRecord::Migration[8.1]
  # Los que se contaban por nivel desde CreateStockCounts.
  BY_LEVEL = %w[LEC-01 LEC-02 LEC-03 LEC-04 LEC-05 TES-04 TES-05 TES-06 TES-11 JAR-01 POL-10].freeze

  def up
    syrups.where(count_unit_size: nil).where("package_size > 0")
          .update_all("count_unit_size = package_size / MAX(COALESCE(package_count, 1), 1)")
    syrups.update_all(count_mode: "bascula")
    ingredients.where(count_mode: "envases", unit: "ml").update_all(count_mode: "bascula")
  end

  def down
    syrups.where.not(external_id: BY_LEVEL).update_all(count_mode: nil, count_unit_size: nil)
    ingredients.where(external_id: BY_LEVEL).update_all(count_mode: "envases")
  end

  private

  def ingredients = Class.new(ActiveRecord::Base) { self.table_name = "ingredients" }
  def syrups = ingredients.where("section LIKE 'JARABE%'").where(unit: "ml")
end
