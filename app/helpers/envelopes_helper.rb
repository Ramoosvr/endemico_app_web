module EnvelopesHelper
  # En qué se fue (o por qué regresó) el dinero de un sobre.
  def envelope_out_label(record)
    case record
    when SupplierPayment then "🧾 #{record.supplier} · #{record.description}"
    when SupplierRefund then "↩️ Devolución de #{record.supplier} · #{record.reason}"
    when CashWithdrawal then "💰 Sacado de los sobres#{" · #{record.reason}" if record.reason.present?}"
    when CashDeposit then "💵 Pasó a la caja#{" · #{record.reason}" if record.reason.present?}"
    end
  end
end
