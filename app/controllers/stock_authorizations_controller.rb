# Autorizaciones de un corte cuyo conteo de stock no cuadra: la barista la pide
# desde el corte, le llega a Bedelia por Slack (CorteBot) y ahí la resuelve.
# Esta pantalla es para que un admin vea el historial o la resuelva si hace falta.
class StockAuthorizationsController < ApplicationController
  before_action :require_admin!, only: [ :index, :authorize, :reject ]

  def index
    @pending = StockCountAttempt.pending.includes(:user).recent
    @money_pending = MoneyCountAttempt.pending.includes(:user).recent
    @history = [ StockCountAttempt, MoneyCountAttempt ].flat_map { |m| m.where.not(status: "pendiente").includes(:user).recent.limit(50).to_a }
                                                       .sort_by(&:created_at).last(50).reverse
  end

  # Desde el formulario del corte. No guarda el corte: lo capturado se queda
  # como borrador en el iPad y la barista regresa a la misma pantalla.
  def create
    form = params.require(:cash_count)
    count = current_user.cash_counts.build(kind: form[:kind].to_s, shift: form[:shift].to_s)
    count.counted_stock = params.fetch(:stock_count, {}).permit(*CashCount::STOCK_COUNT_CODES).to_h
    back = new_cash_count_path(kind: count.kind.presence_in(CashCount::KINDS) || "cierre",
                               shift: params[:page_shift].to_s.presence_in(CashCount::SHIFTS))
    missing = count.read_stock_count
    return redirect_to(back, alert: "Falta contar: #{missing.join(', ')}") if missing.any?
    return redirect_to(back, notice: "El stock ya cuadra: puedes guardar el corte.") if count.stock_mismatches.empty?

    attempt = StockCountAttempt.request!(count, reason: form[:stock_reason])
    CorteBot.requested(attempt)
    redirect_to back, notice: "Se le pidió autorización a #{CorteBot.approver_for(attempt)[:name]}. Cuando la apruebe, regresa aquí y guarda el corte."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to back, alert: e.record.errors.map(&:message).to_sentence
  end

  def authorize
    attempt = StockCountAttempt.find(params[:id])
    attempt.authorize!(by: current_user.name, user: current_user)
    redirect_to stock_authorizations_path, notice: "Autorizado. El inventario quedó como lo contaron y ya pueden guardar el corte."
  rescue StockCountAttempt::Stale => e
    attempt.reject!(by: "El sistema") if e.is_a?(StockCountAttempt::Moved)
    redirect_to stock_authorizations_path, alert: e.message
  end

  def reject
    StockCountAttempt.find(params[:id]).reject!(by: current_user.name)
    redirect_to stock_authorizations_path, notice: "Rechazado. En el corte les va a decir que cuenten otra vez."
  rescue StockCountAttempt::Stale => e
    redirect_to stock_authorizations_path, alert: e.message
  end
end
