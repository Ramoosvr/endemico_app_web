# Pago a Calido del 31 de diciembre de 2026: US$104 a $18 = $1,872 (Diego, 2 ene).
# Cubre los $480 del ticket 29 (16 panqués, 23 dic) y $1,392 de saldo viejo que
# nunca se capturó: Calido queda en $0. Los dólares son de antes del 23 dic,
# cuando los sobres no anotaban dólares; por eso no dice de qué sobre salió y no
# mueve ni la caja ni los sobres de ahora.
class RecordCalidoUsdPayment < ActiveRecord::Migration[8.0]
  NOTE = "Saldo viejo pagado con US$104 el 31 dic (anotado el 2 ene)".freeze
  PAID_AT = "2026-12-31 12:00".freeze

  def up
    [ SupplierPayment, ArrivalTicket, EnvelopeDraw ].each(&:reset_column_information)
    user = User.find_by(name: "diego")
    ticket = ArrivalTicket.pending_payment.find_by(id: 29)
    unless user && ticket && SupplierPayment.normalize(ticket.supplier) == "calido" && ticket.owed == 480
      say "No está el ticket 29 de Calido con $480 pendientes: no se anota nada"
      return
    end

    at = Time.find_zone!("America/Mazatlan").parse(PAID_AT)
    payment = SupplierPayment.new(
      user: user, supplier: ticket.supplier, amount: 1872, paid_with: "dolares_sobres", usd_paid: 104, usd_rate: 18,
      description: "Saldo viejo $1,392 y 16 panqués del 23 dic $480. Dólares de antes del 23 dic, sin sobre anotado",
      created_at: at
    )
    payment.save!(validate: false) # no hay un sobre con esos dólares al cual ligarlo
    ArrivalTicket.create!(user: user, supplier: ticket.supplier, opening_balance: true, extra_cost: 1392,
                          extra_note: "Saldo anterior", note: NOTE, consignment: true,
                          supplier_payment: payment, created_at: at)
    InventoryMovement.where(id: ticket.unpaid_entradas.map(&:id)).update_all(supplier_payment_id: payment.id)
    ArrivalTicket.settle!(payment)
    say "Pago #{payment.id} a Calido anotado: $1,872 (US$104)"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
