# Métricas de la promoción "bebida gratis" por link (endemicocafe.com/bebida-gratis).
# Los conteos vienen de Supabase; el costo en insumos de lo canjeado sale del POS.
# Esas bebidas van en $0: no suman a ventas, solo a costo.
class AppPromosController < ApplicationController
  before_action :require_admin!

  CAMPAIGN = "navidad-2026".freeze

  def show
    @campaign = CAMPAIGN
    @stats = Rails.cache.fetch("app_promo:#{CAMPAIGN}", expires_in: 1.minute) do
      AppLink::Client.loyalty("promo_stats", campaign: CAMPAIGN)
    end
    @cost = redeemed_cost(Array(@stats["redeemed_pos_orders"]))
  rescue AppLink::Client::Error => e
    @error = e.message
  end

  private

  # Costo en insumos (Matriz) de las bebidas gratis de esas ventas.
  def redeemed_cost(order_ids)
    ids = order_ids.map(&:to_i).select(&:positive?)
    return 0.to_d if ids.empty?

    items = OrderItem.where(order_id: Order.completed.where(id: ids).select(:id))
                     .where(reward: AppLink::Loyalty::FREE_STAMPS)
                     .includes(:order, :removed_ingredients, :extras,
                               chosen_options: { option_choice: [ :ingredient, { option_choice_ingredients: :ingredient } ] },
                               product: [ { recipe_lines: :ingredient }, { product_ingredients: :ingredient } ])
                     .to_a
    Costing::ItemCosts.new(items).call.values.sum { |r| r.cost.to_d }
  end
end
