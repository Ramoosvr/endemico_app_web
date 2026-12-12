class OptionGroupsController < ApplicationController
  before_action :require_admin!
  before_action :set_product
  before_action :set_option_group, only: [ :update, :destroy, :agregar_insumo ]

  def create
    og = @product.option_groups.build(permitted_params)
    og.position = @product.option_groups.maximum(:position).to_i + 1

    if og.save
      redirect_to product_path(@product), notice: "Grupo de opciones creado."
    else
      redirect_to product_path(@product), alert: og.errors.full_messages.to_sentence
    end
  end

  def update
    if @option_group.update(permitted_params)
      redirect_to product_path(@product), notice: "Grupo actualizado."
    else
      redirect_to product_path(@product), alert: @option_group.errors.full_messages.to_sentence
    end
  end

  def destroy
    if OrderItemOptionChoice.where(option_choice_id: OptionChoice.where(option_group_id: @option_group.id).select(:id)).exists?
      # Past sales point to these choices: hide the group instead of deleting it.
      @option_group.update!(active: false)
    else
      @option_group.destroy
    end
    redirect_to product_path(@product), notice: "Grupo eliminado."
  end

  # Adds an insumo as a choice of this group ("Aderezo de ajo" -> "Ajo" in
  # Sandwich · Aderezo): choosing it deducts that insumo. An Aderezo choice of
  # a batch product also shows up in Preparación.
  def agregar_insumo
    ing = Ingredient.active.find_by(id: params[:ingredient_id])
    return redirect_to(product_path(@product, anchor: "opciones"), alert: "Elige un insumo.") unless ing

    if (dup = @option_group.option_choices.find_by(ingredient_id: ing.id))
      return redirect_to(product_path(@product, anchor: "opciones"), alert: "#{ing.name} ya está en #{@option_group.name} como \"#{dup.name}\".")
    end
    choice = @option_group.option_choices.create!(
      name: OptionChoice.name_from_insumo(ing.name, @option_group.name),
      ingredient: ing, extra_price: 0, available: true,
      position: @option_group.option_choices.maximum(:position).to_i + 1
    )
    redirect_to product_path(@product, anchor: "opciones"),
                notice: "#{choice.name} agregado a #{@option_group.name}: al elegirlo se descuenta #{ing.name}."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to product_path(@product, anchor: "opciones"), alert: e.record.errors.full_messages.to_sentence
  end

  private

  def set_product
    @product = Product.find(params[:product_id])
  end

  def set_option_group
    @option_group = @product.option_groups.find(params[:id])
  end

  def permitted_params
    params.require(:option_group).permit(
      :name, :required, :selection_mode, :max_choices, :included_choices, :extra_choice_price,
      option_choices_attributes: [ :id, :name, :extra_price, :default_selected, :available, :ingredient_id, :_destroy ]
    )
  end
end
