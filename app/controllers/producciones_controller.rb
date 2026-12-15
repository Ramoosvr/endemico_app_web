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
                       leftover_grams: grams_param(:leftover_grams), grams: grams_param(:grams),
                       leftover_destination: params[:leftover_destination])
      else
        product = Product.find_by(id: params[:product_id])
        Production.new(kind: "sandwich", user: current_user, product: product,
                       quantity: Integer(params[:quantity].to_s, exception: false),
                       bread_choice: OptionChoice.find_by(id: params[:bread_choice_id]),
                       extra_choice_ids: (Array(params[:extra_choice_ids]).compact_blank.map(&:to_i) if params.key?(:extra_choice_ids)))
      end
    production.apply!
    notice = success_text(production)
    remy(remy_text(production))
    redirect_to produccion_path, notice: notice
  rescue ActiveRecord::RecordInvalid => e
    redirect_to produccion_path, alert: e.record.errors.map(&:message).to_sentence
  end

  def anular
    production = Production.find(params[:id])
    production.annul!(by: current_user)
    remy("↩️ *#{current_user.name.to_s.capitalize}* anuló la preparación de #{production.label}: los insumos regresaron al stock.")
    redirect_to produccion_path, notice: "Se anuló #{production.label}: los insumos regresaron al stock."
  rescue ArgumentError => e
    redirect_to produccion_path, alert: e.message
  end

  private

  # Remy (Chef) avisa en Slack cada preparación. Nunca frena el registro.
  def remy(text)
    SlackNotifier.post_later(text, url: SlackNotifier.chef_url)
  rescue StandardError => e
    Rails.logger.error("[remy] #{e.class}: #{e.message}")
  end

  # "✅ *Perla* preparó *Pesto*: salieron 435 g, sobrante se queda 20 g. Hay 455 g."
  def remy_text(p)
    who = "*#{current_user.name.to_s.capitalize}*"
    if p.aderezo?
      unit = Production.unit_for(p.output_ingredient)
      fmt = ->(n) { n.to_d.round(1).to_s.sub(/\.0\z/, "") }
      left = p.leftover_text ? ", #{p.leftover_text}" : ""
      "✅ #{who} preparó *#{p.output_ingredient.name}*: salieron #{fmt.(p.grams)} #{unit}#{left}. Hay #{fmt.(p.output_ingredient.reload.stock)} #{unit}."
    else
      "✅ #{who} preparó *#{p.label}*. Preparados ahora: #{p.product.stock}."
    end
  end

  # Blank stays nil so the "obligatorio" validation fires.
  def grams_param(key)
    raw = params[key].to_s.strip.tr(",", ".")
    raw.match?(/\A\d+(\.\d+)?\z/) ? raw.to_d : nil
  end

  def success_text(p)
    if p.aderezo?
      unit = Production.unit_for(p.output_ingredient)
      left = p.leftover_text ? " (#{p.leftover_text})" : ""
      "Listo: #{p.output_ingredient.name} queda en #{p.output_ingredient.reload.stock.to_d.round(1).to_s.sub(/\.0\z/, '')} #{unit}#{left}."
    else
      "Listo: #{p.label}. Preparados ahora: #{p.product.reload.stock}."
    end
  end
end
