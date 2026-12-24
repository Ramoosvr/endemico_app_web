# "Nueva bebida" en Pruebas y cortesías: todo lo que llevó una bebida que no
# está en el menú, para descontarlo del stock y ver cuánto se gasta en pruebas.
class DrinkTestsController < ApplicationController
  before_action :require_admin!, only: :annul

  # Lo que no va en una bebida.
  HIDDEN_SECTIONS = /EQUIPO|LIMPIEZA/i

  def new
    @rows = []
    load_catalog
  end

  def create
    @rows = Array(params[:lines].respond_to?(:values) ? params[:lines].values : params[:lines]).filter_map do |line|
      line.permit(:ingredient_id, :name, :amount, :unit, :cost).to_h if line.respond_to?(:permit)
    end
    test = DrinkTest.register!(user: current_user, name: params[:name], note: params[:note], rows: @rows)
    redirect_to pruebas_path, notice: "Prueba de #{test.name} guardada. Ya se descontó del stock."
  rescue DrinkTest::Invalid => e
    flash.now[:alert] = e.message
    load_catalog
    render :new, status: :unprocessable_entity
  end

  def annul
    test = DrinkTest.find(params[:id])
    if test.annul!(by: current_user)
      redirect_to pruebas_path, notice: "Prueba de #{test.name} anulada. Todo regresó al stock."
    else
      redirect_to pruebas_path, alert: "Esa prueba ya estaba anulada."
    end
  end

  private

  def load_catalog
    units = DrinkUnits.new
    @catalog = Ingredient.by_section.includes(:alternates).reject { |i| i.alternate? || i.section_label.match?(HIDDEN_SECTIONS) }.map do |i|
      { id: i.id, name: i.name, section: i.section_label, unit: i.unit, stock: i.total_stock.to_f,
        cost: i.effective_unit_cost.to_f, units: units.for(i).transform_values(&:to_f),
        search: [ i.name, i.brand, *i.active_alternates.map(&:name) ].compact.join(" ") }
    end
  end
end
