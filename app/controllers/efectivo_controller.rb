# Efectivo: every cash movement and how much there should be right now
# (Cash::Ledger). Also records cash taken out of the drawer or the envelopes.
class EfectivoController < ApplicationController
  require_section :efectivo, only: :index
  before_action :require_admin!, except: :index

  DAYS = 14

  def index
    @ledger = Cash::Ledger.new.call
    @days = params[:dias].to_i.clamp(DAYS, 365)
    since = @days.days.ago.beginning_of_day
    @rows = @ledger.rows.select { |r| r.at >= since }.reverse
    @older = @ledger.rows.any? { |r| r.at < since }
    @envelopes = CashCount.open_envelopes
    @withdrawals = CashWithdrawal.includes(:user, :annulled_by_user).recent.limit(15)
    @deposits = CashDeposit.includes(:user, :annulled_by_user).recent.limit(15)
  end

  def retiro
    amount = params[:amount].to_s.delete(",").to_d
    source = CashWithdrawal::SOURCES.key?(params[:source]) ? params[:source] : "caja"
    if amount <= 0
      redirect_to efectivo_path, alert: "Escribe cuánto se sacó." and return
    end
    w = current_user.cash_withdrawals.create!(amount: amount, source: source, reason: params[:reason].to_s.strip.presence, envelope_picks: envelope_params)
    redirect_to efectivo_path, notice: "#{w.source_label}: $#{format('%.2f', w.amount)} registrado.#{" Sobre #{w.envelope_codes}." if w.from_envelopes?}"
  rescue ActiveRecord::RecordInvalid => e
    redirect_to efectivo_path, alert: "No se pudo registrar: #{e.record.errors.full_messages.to_sentence}"
  end
end
