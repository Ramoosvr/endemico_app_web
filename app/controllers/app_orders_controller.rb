# "Pedidos de la app": los pedidos pagados en la app de clientes. Entran solos
# (ya cobrados) y la barra los marca Preparando → Listo → Entregado.
class AppOrdersController < ApplicationController
  def index
    @errors = AppLink::Importer.run.errors.presence || Rails.cache.read("app_link:errors") || []
    @orders = Order.app_in_progress
                   .includes(order_items: [ :product, :removed_ingredients, :extras, :chosen_options ])
                   .order(:completed_at)
    @connected = AppLink::Client.configured?
    @open = Setting.get(:app_orders_open)
  end

  # Lo llama cada pantalla del POS cada 5 segundos: trae pedidos nuevos y
  # devuelve cuántos hay para el aviso con sonido.
  def poll
    result = AppLink::Importer.run
    waiting = Order.app_in_progress.where(app_status: "received")
    newest = waiting.maximum(:updated_at)
    render json: {
      waiting: waiting.count,
      in_progress: Order.app_in_progress.count,
      # Cambia cuando entra un pedido o regresa a "Nuevos" (el cliente eligió un cambio): suena el timbre.
      newest: newest ? (newest.to_f * 1000).to_i : nil,
      errors: result.errors.first(3)
    }
  end

  def advance
    order = Order.from_app.find(params[:id])
    to = AppLink::Orders::NEXT[order.app_status]
    if to.nil?
      redirect_back_or_app and return
    end
    AppLink::Orders.advance!(order, to: to)
    redirect_back_or_app notice: "#{label_for(order)}: #{STATUS_LABELS[to]}."
  rescue AppLink::Orders::Error, ActiveRecord::RecordNotFound => e
    redirect_back_or_app alert: e.message
  end

  def refund
    unless admin? || valid_pin?(params[:pin])
      redirect_back_or_app alert: "PIN inválido. Pide al admin el código de autorización." and return
    end
    if params[:prepared].blank?
      redirect_back_or_app alert: "Indica si el pedido ya se preparó." and return
    end

    order = Order.from_app.completed.find(params[:id])
    prepared = ActiveModel::Type::Boolean.new.cast(params[:prepared])
    AppLink::Orders.refund!(order, reason: params[:reason], prepared: prepared, user: current_user)
    detail = prepared ? "Los insumos se registraron como merma." : "Los insumos regresaron al stock."
    redirect_back_or_app notice: "#{label_for(order)} devuelto: el cliente recibe su dinero. #{detail}"
  rescue ActiveRecord::RecordNotFound
    redirect_back_or_app alert: "El pedido no existe o ya fue devuelto."
  rescue AppLink::Orders::Error, ArgumentError, ActiveRecord::RecordInvalid => e
    redirect_back_or_app alert: "No se pudo devolver: #{e.message}"
  end

  # "No se puede preparar → ofrecer un cambio": el cliente elige otra cosa en la app.
  def offer_swap
    order = Order.from_app.completed.find(params[:id])
    # target: "item:<id>" (la bebida completa) u "opt:<id>" (solo esa opción de una línea).
    kind, id = params[:target].to_s.split(":", 2)
    option = OrderItemOptionChoice.joins(:order_item).where(order_items: { order_id: order.id }).find(id) if kind == "opt"
    item = option ? option.order_item : order.order_items.find(kind == "item" ? id : params[:item_id])
    AppLink::Swap.offer!(order, item: item, option: option, reason: params[:reason], user: current_user)
    redirect_back_or_app notice: "#{label_for(order)}: se le ofreció un cambio a #{order.customer_name}. Tiene #{AppLink::Swap.minutes_left(order)} minutos para elegir; si no, se le devuelve el dinero solo."
  rescue ActiveRecord::RecordNotFound
    redirect_back_or_app alert: "El pedido o la bebida ya no existen."
  rescue AppLink::Swap::Error => e
    redirect_back_or_app alert: "No se pudo ofrecer el cambio: #{e.message}"
  end

  # Abrir o cerrar los pedidos de la app (mucha fila, se acabó algo, cierre).
  def store
    open = ActiveModel::Type::Boolean.new.cast(params[:open])
    AppLink::Client.orders("store", open: open)
    Setting.set(:app_orders_open, open)
    redirect_to app_orders_path, notice: open ? "La app ya recibe pedidos." : "Pedidos de la app cerrados: los clientes ven \"cerrado por ahora\"."
  rescue AppLink::Client::Error => e
    redirect_to app_orders_path, alert: "No se pudo cambiar: #{e.message}"
  end

  STATUS_LABELS = { "preparing" => "preparando", "ready" => "listo para recoger", "completed" => "entregado" }.freeze

  private

  # Los botones del pedido están en "Pedidos de la app" y en Pendientes: regresa a la pantalla donde se tocó.
  def redirect_back_or_app(**flash_options)
    redirect_back fallback_location: app_orders_path, allow_other_host: false, **flash_options
  end

  def label_for(order)
    "Pedido de la app ##{order.app_order_number}"
  end
end
