# Pagos a proveedores en efectivo salen de los sobres de la semana (lunes a
# domingo), no del turno: envelope_week guarda el lunes de la semana a la que
# se cargó el pago. Los pagos anteriores quedan en nil porque ya se restaron
# en su corte.
# cash_difference: lo que sobró (+) o faltó (−) en el sobre de un cierre que
# se guardó sin cuadrar.
class AddEnvelopeWeekAndCashDifference < ActiveRecord::Migration[8.1]
  def change
    add_column :supplier_payments, :envelope_week, :date
    add_index  :supplier_payments, :envelope_week
    add_column :cash_counts, :cash_difference, :decimal, precision: 10, scale: 2
  end
end
