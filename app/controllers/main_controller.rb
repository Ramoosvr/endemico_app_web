class MainController < ApplicationController
  FEATURED_LIMIT = 50

  BEBIDA_SUBKIND_ORDER = %w[cafe_negro cafe_con_leche chai_caliente chai_frio frios refrescos otro].freeze

  def index
    @order = current_order
    # An empty barista order goes back to a normal one when leaving Baristas.
    @order.update!(staff: false) if @order.staff? && @order.order_items.empty?
    render_pos
  end

  # Same products as main, charged at what they cost us.
  def baristas
    @order = current_order
    unless @order.staff?
      if @order.order_items.any?
        redirect_to main_path, alert: "Hay un pedido de cliente abierto. Cóbralo o vacíalo antes de entrar a Baristas."
        return
      end
      @order.update!(staff: true)
    end
    render_pos
  end

  private

  def render_pos
    @staff = @order.staff?
    includes = [ :product_ingredients, { option_groups: :option_choices } ]

    @bebidas = featured_or_fallback("bebida", includes)
    @bebidas_by_subkind = @bebidas
                           .group_by { |p| p.subkind.presence || "otro" }
                           .sort_by { |sub, _| BEBIDA_SUBKIND_ORDER.index(sub) || 99 }
    @comida  = featured_or_fallback("comida", includes)
    @postres = featured_or_fallback("postre", includes)

    @order_items = @order.order_items.includes(:product, :removed_ingredients, :extras, :chosen_options)
    render :index
  end

  def featured_or_fallback(kind, includes)
    scope = Product.active.where(kind: kind).includes(includes)
    featured = scope.where(featured: true).order(:name).limit(FEATURED_LIMIT).to_a
    return featured if featured.any?
    scope.order(:name).limit(FEATURED_LIMIT).to_a
  end
end
