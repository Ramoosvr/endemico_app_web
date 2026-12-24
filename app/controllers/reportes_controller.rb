class ReportesController < ApplicationController
  require_section :reportes

  def index
    @from = parse_date(params[:from])
    @to   = parse_date(params[:to])
    @status = params[:status].presence
    @method = params[:method].presence
    @user_id = params[:user_id].presence
    @milk = params[:leche].presence

    scope = Order.where(status: %w[completed cancelled])
                 .includes(:user, :payment_method_changed_by_user, :refunded_by_user,
                           order_items: [ :product, :chosen_options, :removed_ingredients, :extras ])
                 .order(Arel.sql("COALESCE(orders.completed_at, orders.updated_at) DESC"))

    if @from || @to
      from = @from || Time.at(0)
      to   = @to   || Time.current.end_of_day
      scope = scope.where("(orders.completed_at BETWEEN ? AND ?) OR (orders.updated_at BETWEEN ? AND ?)", from, to, from, to)
    end

    scope = scope.where(status: @status)             if @status.present?
    scope = scope.where(payment_method: @method)     if @method.present?
    scope = scope.where(user_id: @user_id)           if @user_id.present?
    if @milk
      scope = scope.where(id: Order.joins(order_items: :chosen_options)
                                   .where("LOWER(TRIM(order_item_option_choices.option_group_name)) = 'leche'")
                                   .where(order_item_option_choices: { choice_name: @milk }).select(:id))
    end

    @orders = scope

    # Las sumas van sin includes ni order: con includes(order_items) Rails hace
    # JOIN a los productos y suma el total del pedido una vez por cada producto.
    totals = scope.except(:includes, :order)
    completed = totals.where(status: "completed")

    @summary = {
      count:      totals.count,
      completed:  completed.count,
      cancelled:  totals.where(status: "cancelled").count,
      revenue:    completed.sum(:total),
      by_method:  completed.group(:payment_method).sum(:total),
      by_user:    completed.joins(:user).group("users.name").sum(:total)
    }

    @users = User.order(:name)
    @milk_names = OrderItemOptionChoice.where("LOWER(TRIM(option_group_name)) = 'leche'").distinct.order(:choice_name).pluck(:choice_name)
    @milk_summary = milk_summary
  end

  private

  # Leche en el periodo (o los últimos 7 días si no hay fechas): cuántas bebidas
  # llevaron cada leche y cuántos ml restó el sistema de cada insumo de leche.
  # Para comparar contra lo que de verdad se gastó (si se acaba antes, algo no
  # se está registrando: leche mal elegida, sobrante de la jarra, merma).
  def milk_summary
    from = @from || 6.days.ago.beginning_of_day
    to = @to&.end_of_day || Time.current.end_of_day
    drinks = OrderItemOptionChoice.joins(order_item: :order)
                                  .where(orders: { status: "completed", completed_at: from..to })
                                  .where("LOWER(TRIM(order_item_option_choices.option_group_name)) = 'leche'")
                                  .group(:choice_name).sum("order_items.quantity")
    milk_ids = OptionChoice.joins(:option_group).where("LOWER(TRIM(option_groups.name)) = 'leche'")
                           .where.not(ingredient_id: nil).distinct.pluck(:ingredient_id)
    ml = InventoryMovement.where(ingredient_id: milk_ids, kind: "venta", created_at: from..to)
                          .group(:ingredient_id).sum(:quantity)
    names = Ingredient.where(id: milk_ids).to_h { |i| [ i.id, [ i.name, i.unit, i.stock ] ] }
    { from: from, to: to, default_range: @from.nil? && @to.nil?,
      drinks: drinks.sort_by { |_, n| -n },
      used: ml.map { |id, q| { name: names[id][0], unit: names[id][1], used: -q.to_d, stock: names[id][2].to_d } }.sort_by { |r| -r[:used] } }
  end

  def parse_date(value)
    return nil if value.blank?
    Time.zone.parse(value.to_s) rescue nil
  end
end
