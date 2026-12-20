class PedidosController < ApplicationController
  def index
    @order = current_order
    @staff = @order.staff?
    @items = @order.order_items.includes(:product, :removed_ingredients, :extras, :chosen_options)
    @app_link = AppLink::Client.configured?
    @promo_result = Orders::ChristmasPromo.evaluate(@order) if @order.promo.present?
  end
end
