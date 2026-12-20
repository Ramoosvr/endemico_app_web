# Proveedores: el admin puede anular un pago mal registrado, con justificación.
# No se borra: queda tachado en el historial con quién, cuándo y por qué.
class AddAnnulToSupplierPayments < ActiveRecord::Migration[8.1]
  def change
    add_column :supplier_payments, :annulled_at, :datetime
    add_column :supplier_payments, :annulled_by_user_id, :integer
    add_column :supplier_payments, :annul_reason, :text
  end
end
