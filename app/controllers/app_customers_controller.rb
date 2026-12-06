# "Cliente de la app" en el pedido abierto: sellos con QR o teléfono y canje
# de café gratis o regalado (solo con QR).
class AppCustomersController < ApplicationController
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
