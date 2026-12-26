class MainController < ApplicationController
  FEATURED_LIMIT = 50

  BEBIDA_SUBKIND_ORDER = %w[cafe_negro cafe_con_leche chai_caliente chai_frio frios especiales frappes tes refreshers refrescos otro].freeze

  def index
    @order = current_order
    # An empty barista order goes back to a normal one when leaving Baristas.
    @order.update!(staff: false, barista: nil) if @order.staff? && @order.order_items.empty?
    render_pos
  end

  # Same products as main, charged at what they cost us.
  def baristas
    leave_tab
    @order = current_order
    unless @order.staff?
      if @order.order_items.any?
        redirect_to main_path, alert: "Hay un pedido de cliente abierto. Cóbralo o vacíalo antes de entrar a Baristas."
        return
      end
      @order.update!(staff: true)
    end

    # Antes de pedir, cada barista elige quién es (2 cortesías al día por barista).
    if @order.barista.nil? || params[:cambiar].present?
      @baristas = Barista.active.ordered.to_a
      @used = @baristas.index_with { |b| Orders::StaffAllowance.used_today(b) }
      render :elegir_barista
      return
    end

    @free_left = Orders::StaffAllowance.remaining_for(@order)
    render_pos
  end

  def choose_barista
    @order = current_order
    unless @order.staff?
      redirect_to baristas_path and return
    end
    barista = Barista.active.find_by(id: params[:barista_id])
    if barista.nil?
      redirect_to baristas_path, alert: "Elige tu nombre." and return
    end
    @order.update!(barista: barista, customer_name: barista.name)
    Orders::StaffAllowance.apply!(@order)
    redirect_to baristas_path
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
