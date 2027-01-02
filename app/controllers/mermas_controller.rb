class MermasController < ApplicationController
  before_action :require_admin!, only: :verdict

  def index
    @real = MermaReal.new(period: params[:periodo], date: parse_date(params[:fecha]))
    @bread = BreadSales.new(@real).rows
    @prepared_products = Product.where(active: true, batch_production: true).order(:name).to_a
    # Lo que está a consigna (Calido) no es merma: se regresa al proveedor.
    @ingredients = Ingredient.active.order(:name).reject { |i| SupplierReturn.consigna?(i) }
    # Pan dulce: lo que se renueva cada N días.
    @pan_dulce = @ingredients.select(&:renews?)
    @returnable = SupplierReturn.returnable
    @pending_returns = SupplierReturn.pending.includes(:ingredient).recent.reject { |r| SupplierTerms.consigna?(r.supplier) }
  end

  # Un admin corrige qué fue de verdad una merma. No cambia su valor ni el stock.
  def verdict
    merma = Merma.find(params[:id])
    if merma.update(verdict: params[:verdict].to_s, verdict_by: current_user)
      redirect_to merma_path(periodo: params[:periodo].presence, fecha: params[:fecha].presence, anchor: "merma-real"), notice: "#{merma.ingredient.name}: #{Merma::VERDICTS[merma.verdict].downcase}.", flash: { registro: true }
    else
      redirect_to merma_path, alert: "Elige qué fue."
    end
  end

  # Sándwiches preparados que no se vendieron.
  def preparados
    product = Product.find_by(id: params[:product_id], batch_production: true)
    redirect_to merma_path, alert: "Elige el sándwich." and return unless product
    waste = PreparedWaste.new(product: product, user: current_user,
                              quantity: Integer(params[:quantity].to_s, exception: false),
                              reason: params[:reason].to_s.strip.presence)
    waste.apply!
    redirect_to merma_path, notice: "Merma registrada: #{waste.quantity} #{product.name.downcase} preparado(s). Quedan #{product.reload.stock}."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to merma_path, alert: e.record.errors.map(&:message).to_sentence
  rescue ArgumentError => e
    redirect_to merma_path, alert: e.message
  end

  def create
    ingredient = Ingredient.find(params[:ingredient_id])
    if SupplierReturn.consigna?(ingredient)
      redirect_to merma_path, alert: "#{ingredient.name} es de #{ingredient.supplier} y no va a merma: usa \"Regresar al proveedor\"." and return
    end
    amount = params[:amount].to_s.gsub(",", ".").to_d rescue 0.to_d

    if amount <= 0
      redirect_to merma_path, alert: "La cantidad debe ser mayor que 0." and return
    end

    motive = params[:motive].to_s.presence_in(Merma::MANUAL_MOTIVES)
    detail = params[:reason].to_s.strip.truncate(200).presence
    if motive.nil?
      redirect_to merma_path, alert: "Elige el motivo de la merma." and return
    end
    if motive == Merma::OTHER && detail.nil?
      redirect_to merma_path, alert: "Escribe por qué es merma (elegiste \"Otro\")." and return
    end

    Merma.create!(
      ingredient: ingredient,
      user: current_user,
      amount: amount,
      motive: motive,
      reason: [ motive, detail ].compact.join(": ")
    )

    redirect_to merma_path, notice: "Merma registrada: #{amount} #{ingredient.unit} de #{ingredient.name}."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to merma_path, alert: "No se pudo registrar: #{e.message}"
  end

  private

  # Nunca un día que todavía no llega.
  def parse_date(text)
    [ Date.iso8601(text.to_s), Date.current ].min
  rescue Date::Error
    Date.current
  end
end
