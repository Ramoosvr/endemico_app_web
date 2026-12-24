class PruebasController < ApplicationController
  # Para quién puede ser una cortesía (la barista elige uno al registrarla).
  COURTESY_PEOPLE = %w[Diego Alejandro Emanuel Gael].freeze

  def index
    @products = Product.active.includes({ product_ingredients: :ingredient }, option_groups: :option_choices)
                        .order(:kind, :name)
                        .group_by(&:kind)
    # Bebidas en las mismas secciones y orden que el POS.
    @bebidas_by_subkind = (@products["bebida"] || [])
                            .group_by { |p| p.subkind.presence || "otro" }
                            .sort_by { |sub, _| MainController::BEBIDA_SUBKIND_ORDER.index(sub) || 99 }

    @recent = Order.where(payment_method: "cortesía")
                   .where("completed_at >= ?", 30.days.ago)
                   .includes(:user, order_items: [ :product, :removed_ingredients, :extras, :chosen_options ])
                   .order(completed_at: :desc)
                   .limit(100)

    @drink_tests = DrinkTest.where(created_at: 30.days.ago..).includes(:user, lines: :ingredient)
                            .order(created_at: :desc).to_a
    live = @drink_tests.reject(&:annulled?)
    @drink_tests_count = live.size
    @drink_tests_cost = live.sum(&:cost)
    @drink_tests_usage = DrinkTest.usage(live)
  end

  # Same pop-up and same rules as a sale in the POS (size, flavor, milk,
  # extras, "sin …"), so the stock discounted is what was really served.
  def consume
    product = Product.find(params[:product_id])
    reason  = params[:reason].to_s.strip.presence
    note    = reason == "prueba" ? "PRUEBA — admin" : "CORTESÍA — admin"
    note    = "#{note} (#{params[:note].to_s.strip})" if params[:note].present?
    courtesy_for = nil
    unless reason == "prueba"
      courtesy_for = COURTESY_PEOPLE.find { |name| name == params[:courtesy_for].to_s }
      redirect_to pruebas_path, alert: "Elige para quién es la cortesía." and return unless courtesy_for
    end

    Order.transaction do
      order = current_user.orders.create!(status: "open", total: 0, customer_name: courtesy_for)
      Orders::AddItem.call(order: order, product: product, params: params, notes: note, free: true)
      order.complete!(payment_method: "cortesía")
    end

    redirect_to pruebas_path, notice: "#{product.name} consumido como #{reason || "cortesía"}#{" para #{courtesy_for}" if courtesy_for}. Stock descontado."
  rescue Orders::AddItem::Invalid, ActiveRecord::RecordInvalid => e
    redirect_to pruebas_path, alert: "No se pudo registrar: #{e.message}"
  end
end
