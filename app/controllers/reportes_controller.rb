class ReportesController < ApplicationController
  before_action :require_admin!

  def index
    @from = parse_date(params[:from])
    @to   = parse_date(params[:to])
    @status = params[:status].presence
    @method = params[:method].presence
    @user_id = params[:user_id].presence

    scope = Order.where(status: %w[completed cancelled])
                 .includes(:user, :payment_method_changed_by_user, order_items: :product)
                 .order(Arel.sql("COALESCE(orders.completed_at, orders.updated_at) DESC"))

    if @from || @to
      from = @from || Time.at(0)
      to   = @to   || Time.current.end_of_day
      scope = scope.where("(orders.completed_at BETWEEN ? AND ?) OR (orders.updated_at BETWEEN ? AND ?)", from, to, from, to)
    end

    scope = scope.where(status: @status)             if @status.present?
    scope = scope.where(payment_method: @method)     if @method.present?
    scope = scope.where(user_id: @user_id)           if @user_id.present?

    @orders = scope

    @summary = {
      count:      scope.count,
      completed:  scope.where(status: "completed").count,
      cancelled:  scope.where(status: "cancelled").count,
      revenue:    scope.where(status: "completed").sum(:total),
      by_method:  scope.where(status: "completed").group(:payment_method).sum(:total),
      by_user:    scope.joins(:user).where(status: "completed").group("users.name").sum(:total)
    }

    @users = User.order(:name)
  end

  private

  def parse_date(value)
    return nil if value.blank?
    Time.zone.parse(value.to_s) rescue nil
  end
end
