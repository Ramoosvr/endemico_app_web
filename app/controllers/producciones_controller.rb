# Producción de sandwiches (y cualquier producto por lote). Cualquier usuario
# la registra; anular solo el admin.
class ProduccionesController < ApplicationController
  before_action :require_admin!, only: :anular

  def index
    @products = Product.where(active: true, batch_production: true).order(:name)
    @productions = Production.recent.includes(:product, :user, :annulled_by_user).limit(50)
    @today = Production.where(created_at: Time.current.all_day, annulled_at: nil).group(:product_id).sum(:quantity)
  end

  def create
    product = Product.find_by(id: params[:product_id])
    production = Production.new(product: product, user: current_user, quantity: params[:quantity].to_i)
    production.apply!
    redirect_to produccion_path, notice: "Producción registrada: #{product.name} × #{production.quantity}. Ahora hay #{product.reload.stock}."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to produccion_path, alert: e.record.errors.full_messages.to_sentence
  end

  def anular
    production = Production.find(params[:id])
    production.annul!(by: current_user)
    redirect_to produccion_path, notice: "Se anuló #{production.note_text}: los insumos regresaron al stock."
  rescue ArgumentError => e
    redirect_to produccion_path, alert: e.message
  end
end
