# Tipos de pago a proveedores (Diego, 18 dic):
#   consignment     → el ticket llegó "a consigna": se acumula y se paga el día de corte.
#   opening_balance → "Saldo anterior": lo que ya se le debía al proveedor antes
#                     de usar el POS (sin insumos ni foto; lo registra el admin en Deudas).
class AddConsignmentToArrivalTickets < ActiveRecord::Migration[8.1]
  def change
    add_column :arrival_tickets, :consignment, :boolean, default: false, null: false
    add_column :arrival_tickets, :opening_balance, :boolean, default: false, null: false
  end
end
