# Deudas: a quién le debemos. Lo que llegó en "Llegó mercancía" con pago
# pendiente y todavía no se paga. Lo ven el admin y todos los gerentes.
# Se salda registrando el pago en Proveedores (liga las entradas del ticket).
class DeudasController < ApplicationController
  before_action :require_backoffice!

  def index
    @debts = ArrivalTicket.debts
    @total = @debts.sum { |d| d[:total] }
    @tickets = @debts.sum { |d| d[:tickets].size }
    @oldest = @debts.map { |d| d[:oldest] }.min
  end
end
