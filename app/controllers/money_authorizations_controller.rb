# Autorizaciones de un corte cuyo dinero no cuadra: la barista la pide desde el
# corte, le llega a Bedelia por Slack (CorteBot) y Diego recibe el aviso cuando
# se autoriza. Un admin también la puede resolver en /caja/autorizaciones.
class MoneyAuthorizationsController < ApplicationController
  before_action :require_admin!, only: %i[authorize reject]

  # Desde el formulario del corte. No guarda el corte: lo capturado se queda
  # como borrador en el iPad y la barista regresa a la misma pantalla.
  def create
    form = params.require(:cash_count)
    count = current_user.cash_counts.build(form.permit(:kind, :shift, :sold_card, *CashCount::DENOMINATIONS.map { |d| :"d#{d}" },
                                                       *CashCount::USD_DENOMINATIONS.map { |d| :"usd#{d}" }))
    back = new_cash_count_path(kind: count.kind.presence_in(CashCount::KINDS) || "cierre",
                               shift: params[:page_shift].to_s.presence_in(CashCount::SHIFTS))
    count.read_drawer
    return redirect_to(back, alert: "Escribe lo que se cobró con tarjeta (si no hubo, 0).") if count.kind == "cierre" && count.sold_card.nil?
    return redirect_to(back, notice: "El dinero ya cuadra: puedes guardar el corte.") if count.money_mismatches.empty?

    attempt = MoneyCountAttempt.request!(count, reason: form[:money_reason])
    CorteBot.money_requested(attempt)
    redirect_to back, notice: "Se le pidió autorización a #{CorteBot.approver[:name]}. Cuando la apruebe, regresa aquí y guarda el corte."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to back, alert: e.record.errors.map(&:message).to_sentence
  end

  def authorize
    attempt = MoneyCountAttempt.find(params[:id])
    attempt.authorize!(by: current_user.name)
    CorteBot.money_authorized(attempt)
    redirect_to stock_authorizations_path, notice: "Autorizado. Ya pueden guardar el corte con esa diferencia."
  rescue MoneyCountAttempt::Stale => e
    redirect_to stock_authorizations_path, alert: e.message
  end

  def reject
    MoneyCountAttempt.find(params[:id]).reject!(by: current_user.name)
    redirect_to stock_authorizations_path, notice: "Rechazado. En el corte les va a decir que cuenten otra vez."
  rescue MoneyCountAttempt::Stale => e
    redirect_to stock_authorizations_path, alert: e.message
  end
end
