# Preparación: aderezos (Pesto, Chipotle), cold brew y sándwiches. Cualquier usuario la
# registra; anular solo el admin. Todos los campos son obligatorios.
class ProduccionesController < ApplicationController
  before_action :require_admin!, only: :anular

  # Sándwiches que todavía no se hacen: se ven en gris.
  COMING_SOON = [ "Burrata", "BLT" ].freeze

  def index
    @aderezos = Production.aderezos.to_a
    @products = Product.where(active: true, batch_production: true).order(:name)
                       .includes(option_groups: :option_choices).to_a
    @productions = Production.recent.includes(:product, :user, :annulled_by_user, :output_ingredient, :bread_choice).limit(50)
  end

  def create
    production =
      if params[:kind] == "aderezo"
        Production.new(kind: "aderezo", user: current_user,
                       output_ingredient: Production.aderezos.find_by(id: params[:ingredient_id]),
                       leftover_grams: grams_param(:leftover_grams), grams: grams_param(:grams))
      else
        product = Product.find_by(id: params[:product_id])
        Production.new(kind: "sandwich", user: current_user, product: product,
                       quantity: Integer(params[:quantity].to_s, exception: false),
                       bread_choice: OptionChoice.find_by(id: params[:bread_choice_id]),
                       extra_choice_ids: (Array(params[:extra_choice_ids]).compact_blank.map(&:to_i) if params.key?(:extra_choice_ids)))
      end
    production.apply!
    redirect_to produccion_path, notice: success_text(production)
  rescue ActiveRecord::RecordInvalid => e
    redirect_to produccion_path, alert: e.record.errors.map(&:message).to_sentence
  end

  def anular
    production = Production.find(params[:id])
    production.annul!(by: current_user)
    redirect_to produccion_path, notice: "Se anuló #{production.label}: los insumos regresaron al stock."
  rescue ArgumentError => e
    redirect_to produccion_path, alert: e.message
  end

  private

  # Blank stays nil so the "obligatorio" validation fires.
  def grams_param(key)
    raw = params[key].to_s.strip.tr(",", ".")
    raw.match?(/\A\d+(\.\d+)?\z/) ? raw.to_d : nil
  end

  def success_text(p)
    if p.aderezo?
      unit = Production.unit_for(p.output_ingredient)
      left = p.leftover_grams.to_d.positive? ? " Sobrante a merma: #{p.leftover_grams.to_d.round(1).to_s.sub(/\.0\z/, '')} #{unit}." : ""
      "Listo: #{p.output_ingredient.name} queda en #{p.grams.to_d.round(1).to_s.sub(/\.0\z/, '')} #{unit}.#{left}"
    else
      "Listo: #{p.label}. Preparados ahora: #{p.product.reload.stock}."
    end
  end
end
