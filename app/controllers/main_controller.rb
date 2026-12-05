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

    @bebidas = in_main("bebida", includes)
    @bebidas_by_subkind = @bebidas
                           .group_by { |p| p.subkind.presence || "otro" }
                           .sort_by { |sub, _| BEBIDA_SUBKIND_ORDER.index(sub) || 99 }
    @comida  = in_main("comida", includes)
    @postres = in_main("postre", includes)

    @order_items = @order.order_items.includes(:product, :removed_ingredients, :extras, :chosen_options)
    render :index
  end

  # Products switched on "Se ve en main" in Productos.
  def in_main(kind, includes)
    Product.active.where(kind: kind, featured: true).includes(includes).order(:name).limit(FEATURED_LIMIT).to_a
  end
end
