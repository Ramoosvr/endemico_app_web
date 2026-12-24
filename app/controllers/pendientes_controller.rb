class PendientesController < ApplicationController
  def index
    @orders = Order.pending_preparation
                   .includes(:user, order_items: [ :product, :removed_ingredients, :extras, :chosen_options ])
                   .order(:completed_at).to_a
    # Cuentas abiertas: las que tienen algo por hacer van en la fila; las demás, abajo.
    @tabs = Order.open_tabs.includes(order_items: [ :product, :removed_ingredients, :extras, :chosen_options ]).order(:id).to_a
    @tabs_to_make, @tabs_waiting = @tabs.partition { |t| t.items_to_make.any? }
    @queue = (@orders + @tabs_to_make).sort_by { |o| o.completed_at || o.items_to_make.map(&:sent_at).min }
    # Los pedidos de la app (ya pagados) salen aquí también, con su propio estilo y botones.
    @app_orders = if AppLink::Client.configured?
      Order.app_in_progress
           .includes(order_items: [ :product, :removed_ingredients, :extras, :chosen_options ])
           .order(:completed_at)
    else
      Order.none
    end
  end

  def mark_prepared
    order = Order.find(params[:id])
    if order.open_tab?
      # Solo lo que se veía en la tarjeta: algo recién mandado sigue por hacer.
      ids = Array(params[:item_ids]).map(&:to_i)
      order.order_items.to_make.where(id: ids).update_all(prepared_at: Time.current)
      redirect_to pendientes_path, notice: "Listo lo de #{order.customer_name}. Su cuenta sigue abierta." and return
    end
    order.update!(prepared_at: Time.current)
    redirect_to pendientes_path, notice: "Pedido ##{order.id} marcado como hecho."
  end

  def update_payment
    unless admin? || valid_pin?(params[:pin])
      redirect_to pendientes_path, alert: "PIN inválido. Pide al admin el código de autorización." and return
    end

    order = Order.completed.find(params[:id])
    method = params[:payment_method].to_s
    extra = {}

    if method == "efectivo" && params[:cash_received].present?
      cash = to_decimal(params[:cash_received])
      if cash < order.total.to_d
        redirect_to pendientes_path, alert: "Faltan $#{format('%.2f', order.total.to_d - cash)}: te dieron $#{format('%.2f', cash)} y el total es $#{format('%.2f', order.total)}." and return
      end
      extra[:cash_received] = cash
    end

    if method == "dolares"
      usd_received = to_decimal(params[:usd_received])
      usd_rate     = params[:usd_rate].present? ? to_decimal(params[:usd_rate]) : (Setting.get(:usd_rate) || 18).to_d
      if usd_received <= 0 || usd_rate <= 0
        redirect_to pendientes_path, alert: "Monto en dólares inválido." and return
      end
      if usd_received * usd_rate < order.total.to_d
        redirect_to pendientes_path, alert: "Faltan dólares: equivalen a $#{format('%.2f', usd_received * usd_rate)} y el total es $#{format('%.2f', order.total)}." and return
      end
      extra[:usd_received] = usd_received
      extra[:usd_rate]     = usd_rate
    end

    before = order.payment_method.presence || "sin registrar"
    order.change_payment_method!(method: method, user: current_user, **extra)
    redirect_to pendientes_path, notice: "Pedido ##{order.id}: pago cambiado de #{before} a #{method}."
  rescue ActiveRecord::RecordNotFound
    redirect_to pendientes_path, alert: "El pedido no existe o ya fue devuelto."
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    redirect_to pendientes_path, alert: "No se pudo cambiar el pago: #{e.message}"
  end

  def mark_all_prepared
    now = Time.current
    tabs = Order.tabs_to_make.pluck(:id)
    OrderItem.to_make.where(order_id: tabs).update_all(prepared_at: now)
    count = Order.pending_preparation.update_all(prepared_at: now) + tabs.size
    redirect_to pendientes_path, notice: "#{count} pedido#{count == 1 ? '' : 's'} marcados como hechos."
  end

  private

  def to_decimal(value)
    value.to_s.tr(",", ".").to_d
  rescue ArgumentError
    0.to_d
  end
end
