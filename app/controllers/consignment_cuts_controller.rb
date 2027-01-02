# "Corte de Calido": el día de corte se cuenta lo que queda, el POS dice cuánto
# se vendió y se paga solo eso. Lo puede hacer quien esté en la barra, igual que
# Pago a proveedores.
class ConsignmentCutsController < ApplicationController
  before_action :load_account

  def new
    load_lists
  end

  def create
    left = @account.lines.to_h { |l| [ l.ingredient.id, BigDecimal(params.dig(:left, l.ingredient.id.to_s).to_s.tr(",", "."), exception: false) ] }
    return again("Cuenta cuántas piezas quedan de cada producto.") if left.values.any? { |v| v.nil? || v.negative? }
    if @account.lines.any? { |l| params.dig(:seen, l.ingredient.id.to_s).to_s.to_d != l.ingredient.stock.to_d }
      return again("Se vendió o llegó algo mientras hacías el corte. Vuelve a contar lo que queda.")
    end

    counted = ConsignmentAccount.new(@account.supplier, left: left)
    return again("No hay nada vendido que pagar. Lo que queda pasa al siguiente corte.") unless counted.total.positive?
    # El total que vio el barista tiene que ser el que se paga.
    return again("La cuenta cambió: revísala y vuelve a registrar.") if params[:pay_amount].to_s.to_d != counted.total

    @payment = current_user.supplier_payments.new(
      paid_with: params[:paid_with].to_s, envelope_picks: envelope_params,
      usd_paid: params[:usd_paid].to_s.tr(",", ".").presence, usd_envelope_picks: usd_envelope_params
    )
    @payment.photo.attach(params[:photo]) if params[:photo].present?
    return again(@payment.errors.full_messages.join(". ")) unless counted.pay!(@payment, user: current_user)

    PacoBot.payment(@payment.reload, base_url: request.base_url)
    change = " Mete a la caja el cambio: $#{format('%.2f', @payment.usd_change)} en pesos." if @payment.usd_change.positive?
    redirect_to proveedores_path, notice: "Corte de #{@account.supplier} registrado: $#{format('%.2f', @payment.amount)} por #{@payment.consignment_cut.summary}.#{change}"
  end

  private

  def load_account
    @account = ConsignmentAccount.find(params[:supplier])
    redirect_to proveedores_path, alert: "Ese proveedor no está a consigna." if @account.nil?
  end

  def load_lists
    @envelopes = CashCount.open_envelopes
    @usd_envelopes = CashCount.open_usd_envelopes
    @drawer = Cash::Drawer.new
  end

  def again(message)
    load_lists
    @account = ConsignmentAccount.find(params[:supplier])
    flash.now[:alert] = message
    render :new, status: :unprocessable_entity
  end
end
