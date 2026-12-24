class CashDepositsController < ApplicationController
  # Baristas can add cash too; only admins annul.
  before_action :require_admin!, only: :anular

  def create
    amount = params[:amount].to_s.delete(",").to_d
    if amount <= 0
      redirect_to main_path, alert: "Monto inválido para agregar a caja." and return
    end
    source = CashDeposit::SOURCES.key?(params[:source]) ? params[:source] : "externo"
    deposit = current_user.cash_deposits.create!(amount: amount, source: source, reason: params[:reason].to_s.strip.presence, envelope_picks: envelope_params)
    de = deposit.source == "sobres" ? " (del sobre #{deposit.envelope_codes})" : ""
    redirect_to main_path, notice: "Efectivo agregado a caja#{de}: $#{format('%.2f', deposit.amount)}."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to main_path, alert: "No se pudo agregar el efectivo: #{e.record.errors.full_messages.to_sentence}"
  end

  # A deposit made by mistake: stays in the history marked as annulled.
  def anular
    d = CashDeposit.find(params[:id])
    d.annul!(by: current_user, reason: params[:reason])
    redirect_back fallback_location: efectivo_path,
                  notice: "Entrada de $#{format('%.2f', d.amount)} anulada: deja de contar en la caja#{d.source == 'sobres' ? ' y vuelve a los sobres' : ''}."
  rescue ArgumentError => e
    redirect_back fallback_location: efectivo_path, alert: e.message
  end
end
