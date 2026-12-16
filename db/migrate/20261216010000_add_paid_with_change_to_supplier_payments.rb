# Proveedores: el admin puede corregir con qué se pagó (p. ej. transferencia →
# efectivo de caja) escribiendo por qué. Se guarda lo que había antes, el
# motivo, quién y cuándo.
class AddPaidWithChangeToSupplierPayments < ActiveRecord::Migration[8.1]
  def change
    add_column :supplier_payments, :previous_paid_with, :string
    add_column :supplier_payments, :paid_with_note, :text
    add_column :supplier_payments, :paid_with_changed_at, :datetime
    add_column :supplier_payments, :paid_with_changed_by_id, :integer
  end
end
