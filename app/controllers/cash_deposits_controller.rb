class CashDepositsController < ApplicationController
  before_action :require_admin!

  def create
    amount = params[:amount].to_s.delete(",").to_d
    if amount <= 0
      redirect_to main_path, alert: "Monto inválido para agregar a caja." and return
    end
    deposit = current_user.cash_deposits.create!(amount: amount, reason: params[:reason].to_s.strip.presence)
    redirect_to main_path, notice: "Efectivo agregado a caja: $#{format('%.2f', deposit.amount)}."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to main_path, alert: "No se pudo agregar el efectivo: #{e.message}"
  end

  # A deposit made by mistake: stays in the history marked as annulled.
  def anular
    d = CashDeposit.find(params[:id])
    d.annul!(by: current_user, reason: params[:reason])
    redirect_back fallback_location: efectivo_path,
                  notice: "Entrada de $#{format('%.2f', d.amount)} anulada: deja de contar en la caja."
  rescue ArgumentError => e
    redirect_back fallback_location: efectivo_path, alert: e.message
  end
end
