# Cuentas abiertas de los clientes en mesa. Se ven y se manejan en Pendientes;
# aquí están los botones: agregar, mandar a barra, cobrar, quitar y cerrar.
class TabsController < ApplicationController
  before_action :set_tab, except: :leave

  # Este iPad empieza a trabajar en la cuenta: para agregar o para cobrar.
  def enter
    enter_tab(@tab)
    redirect_to params[:ir] == "cobrar" ? pedido_path : main_path
  end

  def leave
    leave_tab
    redirect_to main_path
  end

  def send_to_bar
    count = @tab.send_to_bar!
    leave_tab
    if count.zero?
      redirect_to pendientes_path, alert: "No había nada nuevo que mandar a barra."
    else
      redirect_to main_path, notice: "#{count} a barra. La cuenta de #{@tab.customer_name} sigue abierta en Pendientes."
    end
  end

  # Quitar algo ya mandado. Si ya se preparó es bebida hecha que no se cobra: pide PIN.
  def remove_item
    item = @tab.order_items.where.not(sent_at: nil).find(params[:item_id])
    if params[:prepared].blank? && item.prepared_at.nil?
      redirect_to pedido_path, alert: "Indica si ya se preparó." and return
    end
    prepared = item.prepared_at.present? || cast_bool(params[:prepared])
    if prepared && !authorized?
      redirect_to pedido_path, alert: "PIN inválido. Pide al admin el código de autorización." and return
    end
    @tab.remove_sent_item!(item, user: current_user, prepared: prepared)
    redirect_to pedido_path, notice: "#{item.product.name} quitado de la cuenta. #{prepared ? 'Sus insumos quedaron como merma.' : 'Sus insumos regresaron al stock.'}"
  rescue ActiveRecord::RecordNotFound
    redirect_to pedido_path, alert: "Ese producto ya no estaba en la cuenta."
  end

  def close
    if @tab.order_items.empty?
      @tab.discard_empty_tab!
      leave_tab
      redirect_to pendientes_path, notice: "Cuenta vacía cerrada." and return
    end
    unless authorized?
      redirect_to pendientes_path, alert: "PIN inválido. Pide al admin el código de autorización." and return
    end
    if params[:prepared].blank?
      redirect_to pendientes_path, alert: "Indica si el pedido ya se preparó." and return
    end
    @tab.cancel_tab!(user: current_user, reason: params[:reason], prepared: cast_bool(params[:prepared]))
    leave_tab
    redirect_to pendientes_path, notice: "Cuenta de #{@tab.customer_name} cerrada sin cobrar. No cuenta como venta."
  end

  rescue_from ArgumentError, ActiveRecord::RecordInvalid do |e|
    redirect_to pendientes_path, alert: e.message
  end

  private

  def set_tab
    @tab = Order.open_tabs.find_by(id: params[:id])
    redirect_to pendientes_path, alert: "Esa cuenta ya se cobró o se cerró." unless @tab
  end

  def authorized? = admin? || valid_pin?(params[:pin])
  def cast_bool(value) = ActiveModel::Type::Boolean.new.cast(value) || false
end
