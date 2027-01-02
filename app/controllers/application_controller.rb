class ApplicationController < ActionController::Base
  stale_when_importmap_changes

  before_action :require_login

  helper_method :current_user, :logged_in?, :admin?, :can_see?, :backoffice?, :current_order, :current_order_or_nil, :pending_orders_count, :app_orders_count, :open_tabs_count

  # Para cada controlador: a qué sección del backoffice pertenece.
  #   require_section :ventas
  def self.require_section(section, **opts)
    before_action(**opts) { require_section!(section) }
  end

  private

  def current_user
    @current_user ||= User.find_by(id: session[:user_id]) if session[:user_id]
  end

  def logged_in?
    current_user.present?
  end

  def admin?
    current_user&.admin?
  end

  def require_login
    redirect_to login_path unless logged_in?
  end

  # Admin, o gerente con esa sección prendida en Usuarios.
  def can_see?(section)
    current_user&.can_see?(section) || false
  end

  def backoffice?
    current_user&.backoffice? || false
  end

  # { "108" => "619.00" }: de qué sobres (id del cierre) salió el dinero.
  def envelope_params = params.permit(sobres: {})[:sobres].to_h
  def usd_envelope_params = params.permit(sobres_usd: {})[:sobres_usd].to_h

  def require_admin!
    return if admin?
    redirect_to main_path, alert: "Esa sección es solo para administradores."
  end

  def require_section!(section)
    return if can_see?(section)
    redirect_to (backoffice? ? backoffice_path : main_path), alert: "No tienes permiso para entrar a esa sección."
  end

  def require_backoffice!
    return if backoffice?
    redirect_to main_path, alert: "Esa sección es solo para administradores."
  end

  # Authorization PIN set in Ajustes (refunds, payment method changes).
  def valid_pin?(pin)
    expected = Setting.get(:refund_pin).to_s.strip
    return false if expected.blank?
    ActiveSupport::SecurityUtils.secure_compare(pin.to_s.strip, expected)
  end

  def current_order
    return nil unless current_user
    @current_order ||= current_order_or_nil || current_user.orders.create!(status: "open", total: 0)
  end

  def current_order_or_nil
    return nil unless current_user
    # La cuenta ya se cobró: al cargar una pantalla nueva se ve el pedido normal.
    leave_tab if request.get? && session[:tab_id].present? && active_tab.nil?
    active_tab || current_user.orders.open.where(tab: false).first
  end

  # La cuenta en la que está trabajando este iPad (agregar o cobrar).
  def active_tab
    return nil if session[:tab_id].blank?
    @active_tab ||= Order.open_tabs.find_by(id: session[:tab_id])
  end

  def enter_tab(order)
    session[:tab_id] = order.id
    @active_tab = @current_order = nil
  end

  def leave_tab
    session.delete(:tab_id)
    @active_tab = @current_order = nil
  end

  # Nombre y para aquí / para llevar se piden al cobrar y llegan con el cobro.
  # Sin productos es un doble toque sobre un pedido ya cobrado: no se guarda,
  # para que ese nombre no se le quede al siguiente cliente.
  def save_customer_from_payment
    return unless Order::SERVICE_MODES.key?(params[:service_mode])
    order = current_order
    return if order.staff? || order.tab? || order.order_items.empty?
    order.update!(customer_name: params[:customer_name].to_s.strip.presence, service_mode: params[:service_mode])
  end

  # Otro iPad pudo cobrar o cerrar la cuenta: que lo que sigue no caiga en otro pedido.
  def tab_still_open
    return if session[:tab_id].blank? || active_tab
    leave_tab
    redirect_to main_path, alert: "Esa cuenta ya se cobró o se cerró en otro iPad."
  end

  def open_tabs_count
    @open_tabs_count ||= Order.open_tabs.count
  end

  def app_orders_count
    Rails.cache.fetch("app_orders_count", expires_in: 3.seconds) do
      Order.app_in_progress.count
    end
  end

  def pending_orders_count
    Rails.cache.fetch("pending_orders_count", expires_in: 3.seconds) do
      Order.pending_preparation.count + Order.tabs_to_make.count
    end
  end
end
