# "Llegó mercancía": baristas and admins add incoming stock of existing
# insumos, picking section -> insumo -> brand from lists (no free text).
# Each entry is an inventory movement of kind "compra" signed by the user;
# Matriz picks up the new stock on its next sync. Aderezos prepared in the
# café are left out: they come in through Preparación.
class EntradasController < ApplicationController
  ANNUL_NOTE = InventoryMovement::ANNUL_NOTE
  # Package units in Matriz -> the insumo's unit. Packages are offered only
  # when both match, so a wrong unit in Matriz can't multiply the stock.
  PACKAGE_UNITS = { "gr" => "g", "g" => "g", "kg" => "kg", "ml" => "ml", "l" => "l",
                    "pza" => "pza", "pieza" => "pza", "piezas" => "pza" }.freeze
  NO_BRAND = "Sin marca".freeze

  before_action :require_admin!, only: %i[anular diferencias conciliar_precio]
  DIFF_PERIODS = [ 7, 30, 90 ].freeze

  def index
    @catalog = catalog
    @selected_section = params[:seccion].presence
    @entries = InventoryMovement.where(kind: "compra").where("quantity > 0")
                                .recent.includes(:ingredient, :user, supplier_payment: :user).limit(40)
    @annulled = annulled_ids
    @suppliers = SupplierPayment.supplier_suggestions
    @open_payments = SupplierPayment.open_payments.map { |p| { id: p.id, key: p.supplier_key, label: p.open_label } }
  end

  def create
    ingredient = Ingredient.active.find_by(id: params[:ingredient_id])
    if ingredient.nil? || ingredient.section_label != params[:section].to_s ||
       brand_of(ingredient) != params[:brand].to_s
      return redirect_to entradas_path, alert: "Elige sección, insumo y marca de las listas."
    end
    if prepared_ids.include?(ingredient.id)
      return redirect_to entradas_path(seccion: ingredient.section_label),
                         alert: "#{ingredient.name} se prepara aquí: regístralo en Preparación, no en Llegó mercancía."
    end

    amount = number(params[:amount])
    if amount.nil? || amount <= 0
      return redirect_to entradas_path(seccion: ingredient.section_label), alert: "Escribe cuánto llegó."
    end

    # Bot Paco: cuánto costó y a quién, obligatorios para cuadrar los pagos.
    cost = number(params[:cost])
    if cost.nil? || cost <= 0
      return redirect_to entradas_path(seccion: ingredient.section_label), alert: "Escribe cuánto costó lo que llegó."
    end
    if cost > 100_000
      return redirect_to entradas_path(seccion: ingredient.section_label), alert: "El costo es demasiado alto. Revísalo."
    end
    supplier = params[:supplier].to_s.squish.truncate(80, omission: "")
    supplier = SupplierPayment.supplier_suggestions.find { |n| SupplierPayment.normalize(n) == SupplierPayment.normalize(supplier) } || supplier
    if supplier.blank?
      return redirect_to entradas_path(seccion: ingredient.section_label), alert: "Escribe a qué proveedor se le compró."
    end

    # "¿Ya se pagó?": si ese proveedor tiene un pago reciente sin completar,
    # el barista dice si esto entra en ese pago o si aún no se paga.
    open = SupplierPayment.open_payments.select { |p| p.supplier_key == SupplierPayment.normalize(supplier) }
    payment = open.find { |p| p.id.to_s == params[:payment_id].to_s }
    if open.any? && payment.nil? && params[:payment_id] != "no"
      return redirect_to entradas_path(seccion: ingredient.section_label), alert: "Di si lo que llegó de #{supplier} ya se pagó."
    end

    size = package_size(ingredient)
    by_package = params[:mode] == "paquetes" && size
    total = by_package ? amount * size : amount
    detail = by_package ? "#{fmt(amount)} paq. de #{fmt(size)} #{ingredient.unit}" : "#{fmt(amount)} #{ingredient.unit}"
    note = [ "Llegó mercancía: #{detail}", params[:note].to_s.strip.presence ].compact.join(" · ")

    # Pan dulce (se renueva cada N días): lo que quedaba del pan anterior va a
    # merma si el barista lo dice. Se pregunta siempre que quede algo.
    leftover = ingredient.stock.to_d
    if ingredient.renews? && leftover.positive?
      unless %w[merma sigue].include?(params[:leftover])
        return redirect_to entradas_path(seccion: ingredient.section_label),
                           alert: "Di qué pasa con #{fmt(leftover)} #{ingredient.unit} de #{ingredient.name} que quedaban."
      end
    end

    merma_note = nil
    entry = nil
    Roz.record_arrival(ingredient, total) # antes de sumar: cuánto se había pedido
    Ingredient.transaction do
      if ingredient.renews? && leftover.positive? && params[:leftover] == "merma"
        Merma.create!(ingredient: ingredient, user: current_user, amount: leftover,
                      reason: "Pan anterior (llegó nuevo, se renueva cada #{ingredient.renew_every_days} días)")
        merma_note = " #{fmt(leftover)} #{ingredient.unit} del anterior a merma."
      end
      entry = ingredient.apply_movement!(total, kind: "compra", user: current_user, note: note.truncate(250),
                                         cost: cost, supplier: supplier, supplier_payment: payment)
    end
    PacoBot.entrada_linked(entry) if payment
    paid_note = payment ? " Ya estaba pagado (#{payment.user&.name}, $#{fmt(payment.amount)})." : ""
    paid_note += " Precio distinto a Matriz: #{entry.price_diff_label}." if entry&.price_differs?
    redirect_to entradas_path(seccion: ingredient.section_label),
                notice: "Listo: +#{fmt(total)} #{ingredient.unit} de #{ingredient.name} ($#{fmt(cost)}, #{supplier}).#{merma_note}#{paid_note} Stock: #{fmt(ingredient.reload.stock)} #{ingredient.unit}."
  end

  # Admin: entradas pagadas a otro precio que el de Matriz, y cuánto le pegan
  # a la utilidad (Ganancias usa el costo de Matriz). Interno, no va a Slack.
  def diferencias
    @days = params[:dias].to_i.presence_in(DIFF_PERIODS) || 30
    annulled = InventoryMovement.annulled_entrada_ids
    @entries = InventoryMovement.live_entradas.where.not(cost: nil).where(created_at: @days.days.ago..)
                                .where.not(id: annulled).includes(:ingredient, :user, :price_reviewed_by)
                                .order(created_at: :desc).select(&:price_differs?)
    @more = @entries.select { |e| e.price_diff.positive? }.sum(&:price_diff)
    @less = @entries.select { |e| e.price_diff.negative? }.sum(&:price_diff)
    @pending = @entries.count { |e| e.price_review.nil? || (e.price_review == "actualizar_matriz" && !e.matriz_updated?) }
  end

  def conciliar_precio
    entry = InventoryMovement.live_entradas.find_by(id: params[:id])
    review = params[:review].to_s
    if entry.nil? || !(InventoryMovement::PRICE_REVIEWS.key?(review) || review == "deshacer")
      return redirect_to diferencias_entradas_path, alert: "No se pudo conciliar esa entrada."
    end
    if review == "deshacer"
      entry.update!(price_review: nil, price_reviewed_at: nil, price_reviewed_by: nil)
    else
      entry.update!(price_review: review, price_reviewed_at: Time.current, price_reviewed_by: current_user)
    end
    redirect_to diferencias_entradas_path(dias: params[:dias]), notice: "#{entry.ingredient.name}: #{InventoryMovement::PRICE_REVIEWS[review] || 'sin conciliar'}."
  end

  # Admin only. Never deletes: adds the same amount back out, signed by the
  # admin, so the history shows both the mistake and the fix.
  def anular
    entry = InventoryMovement.find_by(id: params[:id], kind: "compra")
    if entry.nil? || !entry.quantity.positive? || annulled_ids.include?(entry.id)
      return redirect_to entradas_path, alert: "Esa entrada no se puede anular (o ya estaba anulada)."
    end

    entry.ingredient.apply_movement!(-entry.quantity, kind: "compra", user: current_user,
                                     note: "#{ANNUL_NOTE}#{entry.id}")
    entry.update_columns(supplier_payment_id: nil) # ya no cuenta para cuadrar el pago
    redirect_to entradas_path, notice: "Entrada anulada: −#{fmt(entry.quantity)} #{entry.ingredient.unit} de #{entry.ingredient.name}."
  end

  private

  # Aderezos made in the café (Pesto, Chipotle: they have a preparation
  # recipe) only come in through Preparación, never as a purchase.
  def prepared_ids
    @prepared_ids ||= PreparationLine.distinct.pluck(:output_ingredient_id).to_set
  end

  def catalog
    Ingredient.by_section.where.not(id: prepared_ids.to_a).to_a.group_by(&:section_label).map do |section, items|
      {
        section: section,
        items: items.map do |i|
          { id: i.id, name: i.name, brand: brand_of(i), unit: i.unit,
            stock: i.stock.to_f.round(3), package: package_size(i)&.to_f,
            renew: i.renew_every_days, supplier: StockAlert.tienda(i),
            unit_cost: i.effective_unit_cost.to_f }
        end
      }
    end
  end

  def brand_of(ingredient)
    b = ingredient.brand.to_s.strip
    b.blank? || b == "—" || b == "-" ? NO_BRAND : b
  end

  def package_size(ingredient)
    size = ingredient.package_size.to_d
    return nil unless size > 1
    PACKAGE_UNITS[ingredient.package_unit.to_s.strip.downcase] == ingredient.unit ? size : nil
  end

  def annulled_ids
    InventoryMovement.where(kind: "compra").where("note LIKE ?", "#{ANNUL_NOTE}%")
                     .pluck(:note).map { |n| n[/#(\d+)/, 1].to_i }
  end

  def number(raw)
    s = raw.to_s.strip.delete(",")
    return nil if s.blank?
    BigDecimal(s)
  rescue ArgumentError
    nil
  end

  def fmt(x)
    ActiveSupport::NumberHelper.number_to_delimited(x.to_d.round(3).to_s("F").sub(/\.0+\z/, ""))
  end
end
