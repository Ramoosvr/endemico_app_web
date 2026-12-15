# Costo por lote (PEPS), solo admins: cada llegada con su precio pagado,
# cuánto queda y de dónde se está costeando hoy. Lo mismo va a la pestaña
# "Costo por lote" de Matriz.
class LotesController < ApplicationController
  before_action :require_login
  before_action :require_admin!

  def index
    @ingredients = Ingredient.active.where(id: CostLot.select(:ingredient_id)).order(Arel.sql("LOWER(name)"))
    @ingredient = @ingredients.find_by(id: params[:insumo])
    @all = params[:ver] == "todos"
    scope = CostLot.includes(:ingredient).order(received_at: :desc, id: :desc)
    scope = scope.where(ingredient: @ingredient) if @ingredient
    scope = scope.open unless @all
    @lots = scope.limit(500).to_a
    @in_use = CostLot.open.where(ingredient_id: @lots.map(&:ingredient_id).uniq).fifo.to_a
                     .group_by(&:ingredient_id).transform_values { |ls| ls.first.id }
    @value_left = CostLot.open.sum("remaining * unit_cost").to_d
  end
end
