# Los pagos en efectivo registrados desde que se cargan a los sobres (tienen
# envelope_week) pasan al nuevo método "sobres" (dinero semanal). "efectivo"
# vuelve a significar efectivo de caja, que se resta en el cierre del turno.
class MarkEnvelopeSupplierPayments < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE supplier_payments SET paid_with = 'sobres' WHERE paid_with = 'efectivo' AND envelope_week IS NOT NULL"
  end

  def down
    execute "UPDATE supplier_payments SET paid_with = 'efectivo' WHERE paid_with = 'sobres'"
  end
end
