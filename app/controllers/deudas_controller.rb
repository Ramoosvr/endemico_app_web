# Deudas: a quién le debemos. Lo que llegó en "Llegó mercancía" con pago
# pendiente o a consigna y todavía no se paga. Lo ven el admin y todos los gerentes.
# Se salda registrando el pago en Proveedores (liga las entradas del ticket).
class DeudasController < ApplicationController
  before_action :require_backoffice!
  before_action :require_admin!, only: :saldo

  def index
    debts = ArrivalTicket.debts
    @debts = debts.reject { |d| d[:account] }
    @accounts = ConsignmentAccount.all
    @total = debts.sum { |d| d[:total] }
    @tickets = debts.sum { |d| d[:tickets].size }
    @oldest = @debts.map { |d| d[:oldest] }.min
    @suppliers = SupplierPayment.supplier_suggestions
  end

  # Admin: "Saldo anterior", lo que ya se le debía a un proveedor antes de
  # registrar sus entregas en el POS (ej. lo acumulado de Calido a consigna).
  def saldo
    supplier = params[:supplier].to_s.squish
    supplier = SupplierPayment.supplier_suggestions.find { |n| SupplierPayment.normalize(n) == SupplierPayment.normalize(supplier) } || supplier
    amount = BigDecimal(params[:amount].to_s.tr(",", "."), exception: false)
    note = params[:note].to_s.squish.truncate(120, omission: "")
    error =
      if supplier.blank? then "Elige el proveedor."
      elsif amount.nil? || !amount.positive? || amount >= 100_000 then "Escribe cuánto se le debe."
      elsif note.blank? then "Escribe de qué es el saldo (ej. entregas del 12 al 17 dic)."
      end
    return redirect_to(deudas_path, alert: error) if error

    ArrivalTicket.open_balance!(supplier: supplier, amount: amount, note: note, user: current_user)
    redirect_to deudas_path, notice: "Saldo anterior de $#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', amount))} a #{supplier} anotado en Deudas."
  end
end
