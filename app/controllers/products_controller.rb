class ProductsController < ApplicationController
  before_action :require_admin!, except: [ :index ]
  before_action :set_product, only: [ :show, :edit, :update, :destroy, :en_main ]

  # Switch "Se ve en main" on the Productos page.
  def en_main
    @product.update!(featured: params[:on] == "1")
    msg = @product.featured? ? "#{@product.name} ya se ve en main." : "#{@product.name} ya no se ve en main."
    redirect_to stock_path(anchor: "product-#{@product.id}"), notice: msg
  end

  def index
    @products = Product.order(active: :desc, kind: :asc, name: :asc)
    @product = Product.new

    # Secciones del catálogo: activos por tipo (bebidas por subcategoría, en el
    # orden del POS) y los ocultos al final.
    active, @hidden_products = @products.partition(&:active?)
    by_kind = active.group_by(&:kind)
    @catalog_sections = Product::KINDS.filter_map do |kind|
      items = by_kind[kind] || []
      next if items.empty?

      groups =
        if kind == "bebida"
          items.group_by { |p| p.subkind.presence || "otro" }
               .sort_by { |sub, _| MainController::BEBIDA_SUBKIND_ORDER.index(sub) || 99 }
               .map { |sub, ps| [ Product::SUBKIND_LABELS[sub] || "Otros", ps ] }
        else
          [ [ nil, items ] ]
        end
      { kind: kind, items: items, groups: groups }
    end
  end

  def new
    @product = Product.new
  end

  def show
    @ingredients_catalog = Ingredient.ordered
    @new_option_group = @product.option_groups.build
    3.times { @new_option_group.option_choices.build }
  end

  def create
    @product = Product.new(product_params)

    if @product.save
      redirect_to product_path(@product), notice: "#{@product.name} agregado al inventario."
    else
      @products = Product.order(:kind, :name)
      flash.now[:alert] = @product.errors.full_messages.to_sentence
      render :index, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @product.update(product_params)
      redirect_to product_path(@product), notice: "#{@product.name} actualizado."
    else
      flash.now[:alert] = @product.errors.full_messages.to_sentence
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    name = @product.name
    @product.destroy
    redirect_to stock_path, notice: "#{name} eliminado."
  end

  private

  def set_product
    @product = Product.find(params[:id])
  end

  def product_params
    permitted = params.require(:product).permit(:name, :kind, :subkind, :cost, :fixed_cost, :price, :stock, :photo, :ingredients_list, :active, :batch_production)
    # With a Matriz recipe the cost is the fixed cost (Matriz "Costo Total" or
    # typed by hand), or the recipe's when that is left empty.
    permitted.delete(:cost) if @product&.recipe_lines&.any?
    permitted
  end
end
