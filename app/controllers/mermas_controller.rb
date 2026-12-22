class MermasController < ApplicationController
  before_action :require_admin!, only: :verdict

  def index
    @prepared_products = Product.where(active: true, batch_production: true).order(:name).to_a
    @prepared_wastes = PreparedWaste.includes(:product, :user).where(created_at: 30.days.ago..).order(created_at: :desc).limit(50)
    @ingredients = Ingredient.by_section.group_by(&:section_label)
    # Pan dulce (se renueva cada N días): tarjeta rápida como la de sándwiches.
    @pan_dulce = Ingredient.by_section.where("renew_every_days > 0").to_a
    @returnable = SupplierReturn.returnable
    @supplier_returns = SupplierReturn.where(created_at: 30.days.ago..).or(SupplierReturn.pending)
                                      .includes(:ingredient, :user).recent.limit(50).to_a
    range = 30.days.ago..Time.current
    @real = MermaReal.new(range)
    recent = Merma.includes(:ingredient, :user)
                  .where(created_at: range)
                  .order(created_at: :desc)
                  .limit(200)
                  .to_a

    # Insumos sent to merma by a "ya se preparó" refund are summarized under
    # their order below; this list keeps only mermas registered by hand.
    @recent = recent.reject(&:from_refund?)
    @refund_insumos = recent.select(&:from_refund?).group_by { |m| m.reason[/#(\d+)/, 1].to_i }

    @prepared_refunds = Order.refunded
                             .where(refund_prepared: true, refunded_at: range)
                             .includes(:refunded_by_user, order_items: :product)
                             .order(refunded_at: :desc)
  end

  # Un admin corrige qué fue de verdad una merma. No cambia su valor ni el stock.
  def verdict
    merma = Merma.find(params[:id])
    if merma.update(verdict: params[:verdict].to_s, verdict_by: current_user)
      redirect_to merma_path(anchor: "merma-#{merma.id}"), notice: "#{merma.ingredient.name}: #{Merma::VERDICTS[merma.verdict].downcase}.", flash: { registro: true }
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
end
