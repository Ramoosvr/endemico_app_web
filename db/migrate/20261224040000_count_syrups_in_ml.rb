# Diego (23 dic): los jarabes se cuentan en mililitros, no por nivel (¼ ½ ¾):
# botellas cerradas + los ml que quedan en la abierta. Solo cambia cómo se
# captura; no toca stock, conteos ya guardados ni ventas.
class CountSyrupsInMl < ActiveRecord::Migration[8.1]
  # Los que se contaban por nivel desde CreateStockCounts.
  BY_LEVEL = %w[TES-04 TES-05 TES-06 TES-11 JAR-01].freeze

  def up
    syrups.where(count_unit_size: nil).where("package_size > 0")
          .update_all("count_unit_size = package_size / MAX(COALESCE(package_count, 1), 1)")
    syrups.update_all(count_mode: "bascula")
  end

  def down
    syrups.where(external_id: BY_LEVEL).update_all(count_mode: "envases")
    syrups.where.not(external_id: BY_LEVEL).update_all(count_mode: nil, count_unit_size: nil)
  end

  private

  def syrups
    Class.new(ActiveRecord::Base) { self.table_name = "ingredients" }
         .where("section LIKE 'JARABE%'").where(unit: "ml")
  end
end
