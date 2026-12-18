# Baristas and admins record what they paid to a supplier.
class SupplierPaymentsController < ApplicationController
  # Entradas sin pago que se ofrecen para ligar a un pago.
  UNPAID_WINDOW = 14.days

  # Corregir con qué se pagó un pago ya registrado: solo admin.
  before_action :require_admin!, only: :update

  def index
    # Desde Deudas: "Registrar pago" llega con el proveedor y sus entradas.
    @payment = SupplierPayment.new(supplier: params[:supplier].to_s.squish.presence)
    load_lists
  end

  def create
    typed = params.dig(:supplier_payment, :supplier).to_s.squish
    # "fresko" → "Fresko": misma forma de escribir que ya se usa.
    typed = SupplierPayment.supplier_suggestions.find { |n| SupplierPayment.normalize(n) == SupplierPayment.normalize(typed) } || typed
    @payment = current_user.supplier_payments.new(
      supplier: typed,
      paid_with: params.dig(:supplier_payment, :paid_with).to_s,
      description: params.dig(:supplier_payment, :description).to_s.strip,
      amount: params.dig(:supplier_payment, :amount).to_s.tr(",", ".").presence
    )
    photo = params.dig(:supplier_payment, :photo)
    @payment.photo.attach(photo) if photo.present?

    entrada_ids = Array(params[:entrada_ids]).map(&:to_i).uniq
    ticket_ids = Array(params[:ticket_ids]).map(&:to_i).uniq
    if @payment.description.blank? && entrada_ids.any?
      @payment.description = InventoryMovement.unpaid_entradas.where(id: entrada_ids).includes(:ingredient)
                                              .map(&:entrada_label).join(", ").truncate(200)
    end
    if ticket_ids.any?
      saldo = ArrivalTicket.pending_payment.where(id: ticket_ids, opening_balance: true).map(&:owed_label)
      @payment.description = [ @payment.description.presence, *saldo ].compact.join(", ").truncate(200) if saldo.any?
    end
    saved = SupplierPayment.transaction do
      next false unless @payment.save
      # Solo entradas que siguen sin pago (nadie las ligó mientras tanto).
      InventoryMovement.payable_entradas(since: UNPAID_WINDOW.ago).where(id: entrada_ids)
                       .update_all(supplier_payment_id: @payment.id)
      # Saldo anterior (sin insumos): se liga el ticket completo.
      ArrivalTicket.pending_payment.where(id: ticket_ids, opening_balance: true)
                   .update_all(supplier_payment_id: @payment.id)
      ArrivalTicket.settle!(@payment)
      true
    end

    if saved
      PacoBot.payment(@payment.reload, base_url: request.base_url)
      sobres =
        if @payment.envelope_week then " Se descontó de los sobres de la semana #{EnvelopeWeek.new(@payment.envelope_week).label}."
        elsif @payment.paid_with == "efectivo" then " Se descontará de las ventas del turno en el cierre."
        else ""
        end
      cuadre = { cuadra: " Cuadra con lo que llegó.", sobra: " Pagaste $#{format('%.2f', @payment.balance)} más de lo que suman las entradas.",
                 falta: " Faltan $#{format('%.2f', -@payment.balance)} por pagar de lo que llegó." }[@payment.balance_status].to_s
      redirect_to proveedores_path, notice: "Pago registrado: $#{format('%.2f', @payment.amount)} a #{@payment.supplier} (#{@payment.paid_with_label.downcase}).#{sobres}#{cuadre}"
    else
      load_lists
      flash.now[:alert] = @payment.errors.full_messages.join(". ")
      render :index, status: :unprocessable_entity
    end
  end

  # Corregir con qué se pagó, con el motivo. Cantidad, proveedor y foto no cambian.
  def update
    payment = SupplierPayment.find(params[:id])
    before = payment.paid_with_label
    if payment.change_paid_with!(to: params[:paid_with], reason: params[:reason], by: current_user)
      sobres = payment.from_envelopes? ? " Se descontó de los sobres de la semana #{EnvelopeWeek.new(payment.envelope_week).label}." : ""
      redirect_to proveedores_path, notice: "Pago de $#{format('%.2f', payment.amount)} a #{payment.supplier}: #{before} → #{payment.paid_with_label}.#{sobres}"
    else
      redirect_to proveedores_path, alert: payment.errors.full_messages.join(". ")
    end
  end

  # "Ligar entradas": corregir qué entradas de Llegó mercancía cubre un pago.
  def ligar
    @payment = SupplierPayment.includes(:user, entradas: :ingredient).find(params[:id])
    candidates = InventoryMovement.payable_entradas(since: UNPAID_WINDOW.ago).includes(:ingredient).order(:created_at).to_a
    @linked = @payment.entradas.sort_by(&:created_at)
    @same, @others = candidates.partition { |e| e.supplier_key == @payment.supplier_key }
  end

  def relink
    payment = SupplierPayment.find(params[:id])
    ids = Array(params[:entrada_ids]).map(&:to_i).uniq
    SupplierPayment.transaction do
      payment.entradas.where.not(id: ids).update_all(supplier_payment_id: nil)
      InventoryMovement.unpaid_entradas.where(id: ids).update_all(supplier_payment_id: payment.id)
      ArrivalTicket.settle!(payment)
    end
    payment.reload
    PacoBot.relinked(payment, base_url: request.base_url)
    redirect_to proveedores_path, notice: "Listo: el pago de $#{format('%.2f', payment.amount)} a #{payment.supplier} cubre #{payment.entradas.size} #{payment.entradas.size == 1 ? 'entrada' : 'entradas'}. #{helpers.payment_balance_label(payment)}."
  end

  private

  def load_lists
    today = SupplierPayment.where(created_at: Time.current.all_day)
    @today_total = today.sum(:amount)
    @today_count = today.count
    @today_cash = today.where(paid_with: "efectivo").sum(:amount)
    @today_envelopes = today.where(paid_with: "sobres").sum(:amount)
    @week = EnvelopeWeek.current
    @suppliers = SupplierPayment.supplier_suggestions
    @payments = SupplierPayment.recent.includes(:user, :paid_with_changed_by, { entradas: :ingredient }, photo_attachment: :blob).limit(40)
    @selected_entradas = Array(params[:entrada_ids]).map(&:to_i) + Array(params[:ticket_ids]).map { |id| "t#{id.to_i}" }
    @unpaid = InventoryMovement.payable_entradas(since: UNPAID_WINDOW.ago).includes(:ingredient)
                               .order(:created_at).map do |e|
      { id: e.id, key: e.supplier_key, supplier: e.supplier.to_s, label: e.entrada_label, cost: e.cost.to_f,
        date: e.created_at.in_time_zone.strftime("%d/%m %H:%M") }
    end
    # Saldos anteriores sin pagar (Deudas): se pagan igual que una entrada.
    @unpaid += ArrivalTicket.pending_payment.where(opening_balance: true).order(:created_at).map do |t|
      { id: "t#{t.id}", ticket: true, key: SupplierPayment.normalize(t.supplier), supplier: t.supplier,
        label: t.owed_label, cost: t.extra_cost.to_f, date: t.created_at.in_time_zone.strftime("%d/%m %H:%M") }
    end
  end
end
