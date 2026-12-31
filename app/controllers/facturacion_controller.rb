class FacturacionController < ApplicationController
  require_section :facturacion

  FILTERS = %w[pendientes facturados todos].freeze

  def index
    @filter = FILTERS.include?(params[:estado]) ? params[:estado] : "pendientes"
    @from   = parse_date(params[:from])&.beginning_of_day || Time.current.beginning_of_month
    @to     = parse_date(params[:to])&.end_of_day         || Time.current.end_of_day

    base = Order.completed.where(completed_at: @from..@to)

    @count_pending  = base.where(invoiced_at: nil).count
    @count_invoiced = base.where.not(invoiced_at: nil).count
    @sum_pending    = base.where(invoiced_at: nil).sum(:total)
    @sum_invoiced   = base.where.not(invoiced_at: nil).sum(:total)

    scope = case @filter
    when "pendientes" then base.where(invoiced_at: nil)
    when "facturados" then base.where.not(invoiced_at: nil)
    else base
    end

    @orders = scope.includes(:user, { ticket_photo_attachment: :blob }, order_items: :product)
                   .order(completed_at: :desc)
                   .limit(500)
  end

  def toggle
    order = Order.completed.find(params[:id])
    order.update!(invoiced_at: order.invoiced_at ? nil : Time.current)
    msg = order.invoiced_at ? "Ticket ##{order.id} marcado como facturado." : "Ticket ##{order.id} marcado como no facturado."
    redirect_to back_to_list, notice: msg
  rescue ActiveRecord::RecordNotFound
    redirect_to facturacion_path, alert: "Ese ticket no existe o fue devuelto."
  end

  def foto
    order = Order.completed.find(params[:id])
    if params[:photo].blank?
      redirect_to back_to_list, alert: "Elige una foto." and return
    end
    order.ticket_photo.attach(params[:photo])
    if order.valid?
      redirect_to back_to_list, notice: "Foto guardada en el ticket ##{order.id}."
    else
      order.ticket_photo.purge
      redirect_to back_to_list, alert: order.errors.full_messages.to_sentence
    end
  rescue ActiveRecord::RecordNotFound
    redirect_to facturacion_path, alert: "Ese ticket no existe o fue devuelto."
  end

  def quitar_foto
    order = Order.completed.find(params[:id])
    order.ticket_photo.purge
    redirect_to back_to_list, notice: "Foto quitada del ticket ##{order.id}."
  rescue ActiveRecord::RecordNotFound
    redirect_to facturacion_path, alert: "Ese ticket no existe o fue devuelto."
  end

  private

  def back_to_list
    facturacion_path(request.query_parameters.slice("estado", "from", "to"))
  end

  def parse_date(value)
    return nil if value.blank?
    Time.zone.parse(value.to_s)
  rescue ArgumentError
    nil
  end
end
