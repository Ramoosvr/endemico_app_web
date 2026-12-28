# "Cliente de la app" en el pedido abierto: sellos con QR o teléfono y canje
# de café gratis o regalado (solo con QR).
class AppCustomersController < ApplicationController
  before_action :tab_still_open
  before_action :save_customer_from_payment, only: :pay
  before_action :set_order
  before_action :require_link

  def create
    data = AppLink::Loyalty.identify!(@order, params[:code])
    note = data["by_qr"] ? "" : " Con teléfono solo se suman sellos; para canjear escanea su QR."
    redirect_to pedido_path, notice: "#{@order.loyalty_name} ligado al pedido.#{note}"
  rescue AppLink::Loyalty::Error => e
    redirect_to pedido_path, alert: e.message
  end

  def destroy
    AppLink::Loyalty.forget!(@order)
    redirect_to pedido_path, notice: "Se quitó el cliente de la app."
  end

  # Cobro con el saldo de la app (QR de pago que cambia cada 30 s).
  def pay
    if (blocker = @order.promo_blocker)
      redirect_to pedido_path, alert: blocker and return
    end
    result = AppLink::Wallet.charge!(@order, params[:code])
    who = result["name"].to_s.strip.presence || "el cliente"
    redirect_to main_path, notice: "Pedido cobrado con saldo de #{who}: $#{format('%.2f', @order.total)}. Le quedan $#{format('%.2f', result['balance'].to_d)}."
  rescue AppLink::Wallet::Error => e
    redirect_to pedido_path, alert: e.message
  end

  def reward
    item = @order.order_items.find(params[:id])
    if params[:reward].present?
      AppLink::Loyalty.apply_reward!(@order, item, params[:reward].to_s)
      redirect_to pedido_path, notice: "#{item.product.name} queda en $0."
    else
      AppLink::Loyalty.remove_reward!(@order, item)
      redirect_to pedido_path, notice: "Se quitó el premio de #{item.product.name}."
    end
  rescue AppLink::Loyalty::Error, ActiveRecord::RecordNotFound => e
    redirect_to pedido_path, alert: e.message
  end

  private

  def set_order
    @order = current_order
  end

  def require_link
    redirect_to pedido_path, alert: "La conexión con la app no está configurada." unless AppLink::Client.configured?
  end
end
