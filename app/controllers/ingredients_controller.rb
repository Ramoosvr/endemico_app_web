class IngredientsController < ApplicationController
  require_section :insumos
  before_action :set_ingredient, only: [ :edit, :update, :destroy, :compra, :reactivar ]

  def index
    respond_to do |format|
      format.html do
        load_index
        @new_ingredient = Ingredient.new(unit: "pza", category: "otros")
      end
      format.json do
        render json: Ingredient.ordered.select(:id, :name)
      end
    end
  end

  def create
    # JSON path (used by the product configuration UI)
    if request.format.json? || params[:ingredient].is_a?(ActionController::Parameters) && params[:ingredient][:unit].blank?
      name = params.dig(:ingredient, :name).to_s.strip
      if name.blank?
        return render json: { error: "Nombre requerido" }, status: :unprocessable_entity
      end

      ing = Ingredient.active.find_by("LOWER(name) = ?", name.downcase) || Ingredient.create(name: name, unit: "pza")

      if ing.persisted?
        render json: { id: ing.id, name: ing.name }, status: :created
      else
        render json: { error: ing.errors.full_messages.to_sentence }, status: :unprocessable_entity
      end
      return
    end

    # HTML path from /insumos backoffice
    @ingredient = Ingredient.new(ingredient_params.except(:stock))
    initial = number(ingredient_params[:stock])
    @ingredient.initial_stock = initial if initial && @ingredient.initial_stock.to_d.zero?
    apply_matriz_section(@ingredient)
    if @ingredient.errors.none? && @ingredient.save
      @ingredient.apply_movement!(initial, kind: "compra", user: current_user, note: "Alta en el POS") if initial&.nonzero?
      redirect_after_save("Insumo creado.")
    else
      load_index
      @new_ingredient = @ingredient
      render :index, status: :unprocessable_entity
    end
  end

  def edit
    @movements = @ingredient.inventory_movements.recent.includes(:user).limit(30)
    @sold_as = Catalog::SellIngredient.products_for(@ingredient)
  end

  # Stock typed in the form is a physical count: recorded as an adjustment.
  def update
    attrs = ingredient_params
    attrs = attrs.except(*Ingredient::MATRIZ_FIELDS) if @ingredient.managed_by_matriz?
    counted = number(attrs.delete(:stock))
    if attrs[:section].present? && attrs[:section] != @ingredient.section
      attrs[:section_position] = Ingredient.active.where(section: attrs[:section]).minimum(:section_position)
    end
    attrs[:renew_every_days] = attrs[:renew_every_days].presence if attrs.key?(:renew_every_days)
    attrs[:alternate_of_id] = attrs[:alternate_of_id].presence if attrs.key?(:alternate_of_id)
    if @ingredient.update(attrs)
      if counted && counted != @ingredient.stock.to_d
        @ingredient.apply_movement!(counted - @ingredient.stock.to_d, kind: "ajuste", user: current_user,
                                    note: "Conteo capturado en el POS: #{counted}")
      end
      redirect_after_save("Insumo actualizado.")
    else
      @movements = @ingredient.inventory_movements.recent.limit(30)
      @sold_as = Catalog::SellIngredient.products_for(@ingredient)
      render :edit, status: :unprocessable_entity
    end
  end

  # "Llegó producto": adds to stock, in units or in packages.
  # Diego (21 dic): toda la mercancía entra por Llegó mercancía, con ticket y
  # precio (el 16 dic entraron aquí 10 L de leche de coco que no existían).
  # Aquí solo un admin, para correcciones, y diciendo por qué.
  def compra
    return redirect_to(entradas_path, alert: "La mercancía se registra aquí, con su ticket y su precio.") unless admin?
    if params[:note].to_s.strip.blank?
      redirect_to edit_ingredient_path(@ingredient), alert: "Escribe por qué entra sin ticket." and return
    end
    amount = number(params[:amount])
    amount *= @ingredient.package_size.to_d if amount && params[:mode] == "paquetes" && @ingredient.package_size.to_d.positive?
    if amount.nil? || amount <= 0
      redirect_to edit_ingredient_path(@ingredient), alert: "Escribe cuánto llegó." and return
    end
    @ingredient.apply_movement!(amount, kind: "compra", user: current_user, note: params[:note].to_s.strip.presence)
    redirect_to ingredients_path, notice: "Entrada registrada: +#{amount.to_f} #{@ingredient.unit} de #{@ingredient.name}."
  end

  # Archive, never delete: sales and mermas keep pointing to it.
  def destroy
    sold = Catalog::SellIngredient.products_for(@ingredient).map(&:name)
    @ingredient.update!(archived_at: Time.current)
    extra = sold.any? ? " También se quitó de Main: #{sold.to_sentence}." : ""
    redirect_to ingredients_path, notice: "#{@ingredient.name} archivado.#{extra}"
  end

  # Brings an archived insumo back: it counts again in recipes and sales.
  # "Lechuga (archivado 43)" gets its name back when no active one has it.
  def reactivar
    base = @ingredient.name.sub(/\s*\(archivado \d+\)\z/, "")
    name = Ingredient.active.where.not(id: @ingredient.id).where("LOWER(name) = ?", base.downcase).exists? ? @ingredient.name : base
    @ingredient.update!(archived_at: nil, name: name)
    redirect_to ingredients_path, notice: "#{@ingredient.name} reactivado. Revisa su stock con “entrada / editar”."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to ingredients_path, alert: "No se pudo reactivar: #{e.record.errors.map(&:message).to_sentence}"
  end

  def actualizar_recetas
    Matriz::Sync.request_recipes!
    redirect_to recetas_ingredients_path, notice: "Pedido enviado a Matriz. Las recetas se actualizan en menos de un minuto; recarga esta página."
  end

  def recetas
    @result = Matriz::Sync.last_recipe_result
    @requested = Matriz::Sync.recipes_requested?
    @report = RecipeReport.call
  end

  def movimientos
    @movements = InventoryMovement.recent.includes(:ingredient, :user).limit(300)
    @sin_receta = OrderItem.where(inventory_status: %w[sin_receta error]).includes(:product, :order)
                           .order(id: :desc).limit(100)
  end

  private

  # With "Venderlo en Main" checked, also creates (or updates) the product
  # that sells this insumo. The insumo is saved either way.
  def redirect_after_save(message)
    sell = params[:sell]
    return redirect_to(ingredients_path, notice: message) unless sell.is_a?(ActionController::Parameters) && sell[:enabled] == "1"

    product = Catalog::SellIngredient.call(@ingredient, price: sell[:price], section: sell[:section], name: sell[:name])
    redirect_to ingredients_path,
                notice: "#{message} #{product.name} ya está en Main a $#{format('%.2f', product.price)} y cada venta descuenta 1 #{@ingredient.unit}."
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    redirect_to edit_ingredient_path(@ingredient), alert: "#{message} Pero no se pudo poner en Main: #{e.message}."
  end

  # Everything index.html.erb needs, also when "Crear insumo" fails and the
  # page is shown again with the error.
  def load_index
    @ingredients = Ingredient.by_section
    @ingredients_by_section = @ingredients.group_by(&:section_label)
    @sections = Ingredient.active.where.not(section: nil).order(:section_position).distinct.pluck(:section)
    @archived = Ingredient.archived.order(archived_at: :desc).limit(100)
    @valuation = Inventory::Valuation.call(@ingredients.to_a)
    @below_min_count = @ingredients.count(&:below_min?)
    @merma_real = MermaReal.new
  end

  def set_ingredient
    @ingredient = Ingredient.find(params[:id])
  end

  def ingredient_params
    params.require(:ingredient).permit(:name, :unit, :stock, :min_stock, :cost_per_unit, :supplier, :category,
                                       :section, :brand, :package_size, :package_unit, :package_count, :package_price,
                                       :renew_every_days, :alternate_of_id)
  end

  # Diego (10/12): todo insumo nuevo debe elegir una sección de Matriz, para
  # que la hoja lo ponga en su lugar (si no, la sincronización lo repetía).
  def apply_matriz_section(ingredient)
    sections = Ingredient.matriz_sections
    return if sections.empty?

    chosen = sections.find { |s| s.casecmp?(ingredient.section.to_s.strip) }
    if chosen
      ingredient.section = chosen
      ingredient.section_position = Ingredient.active.where(section: chosen).minimum(:section_position)
    else
      ingredient.errors.add(:base, "Elige la sección de Matriz donde va el insumo.")
    end
  end

  def number(raw)
    s = raw.to_s.strip.delete(",")
    return nil if s.blank?
    BigDecimal(s)
  rescue ArgumentError
    nil
  end
end
