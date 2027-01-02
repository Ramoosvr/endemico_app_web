# Baristas and admins record what they paid to a supplier.
class SupplierPaymentsController < ApplicationController
  # Entradas sin pago que se ofrecen para ligar a un pago.
  UNPAID_WINDOW = 14.days
  CUT_NOT_LINKABLE = "Ese pago es un corte a consigna: si está mal, anúlalo y vuelve a hacerlo.".freeze

  # Corregir con qué se pagó un pago ya registrado: solo admin.
  before_action :require_admin!, only: %i[update annul annul_refund]
  # Registrar que un proveedor nos devolvió dinero: gerente o admin.
  before_action :require_backoffice!, only: :refund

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
      amount: params.dig(:supplier_payment, :amount).to_s.tr(",", ".").presence,
      envelope_picks: envelope_params,
      usd_paid: params[:usd_paid].to_s.tr(",", ".").presence,
      usd_envelope_picks: usd_envelope_params
    )
    # A consigna se paga con su corte: ahí se cuenta lo que queda y se paga lo vendido.
    if SupplierTerms.consigna?(typed)
      return redirect_to consignment_cut_path(SupplierPayment.normalize(typed)), alert: "#{typed} está a consigna: se le paga aquí, con su corte."
    end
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
      # Lo que se le regresó a este proveedor y se descuenta en este pago.
      return_ids = SupplierReturn.pending.where(id: Array(params[:return_ids]).map(&:to_i))
                                 .select { |r| r.supplier_key == @payment.supplier_key }.map(&:id)
      SupplierReturn.where(id: return_ids).update_all(supplier_payment_id: @payment.id)
      ArrivalTicket.settle!(@payment)
      true
    end

    if saved
      PacoBot.payment(@payment.reload, base_url: request.base_url)
      sobres =
        if @payment.from_envelopes? then " Salió del sobre #{@payment.envelope_codes}."
        elsif @payment.usd? then usd_notice(@payment)
        elsif @payment.paid_with == "efectivo" then " Ya se restó de lo que debe haber en la caja."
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
    payment.envelope_picks = envelope_params
    payment.usd_envelope_picks = usd_envelope_params
    if payment.change_paid_with!(to: params[:paid_with], reason: params[:reason], by: current_user,
                                 usd_paid: params[:usd_paid].to_s.tr(",", ".").presence)
      sobres = payment.from_envelopes? ? " Salió del sobre #{payment.envelope_codes}." : (payment.usd? ? usd_notice(payment) : "")
      redirect_to proveedores_path, notice: "Pago de $#{format('%.2f', payment.amount)} a #{payment.supplier}: #{before} → #{payment.paid_with_label}.#{sobres}"
    else
      redirect_to proveedores_path, alert: payment.errors.full_messages.join(". ")
    end
  end

  # Anular un pago: solo admin, con justificación. Queda tachado en el historial.
  def annul
    payment = SupplierPayment.find(params[:id])
    if payment.annul!(by: current_user, reason: params[:reason])
      PacoBot.annulled(payment, base_url: request.base_url)
      redirect_to proveedores_path, notice: "Pago anulado: $#{format('%.2f', payment.amount)} a #{payment.supplier}. Lo que cubría vuelve a quedar sin pagar (en Deudas)."
    else
      redirect_to proveedores_path, alert: payment.errors.full_messages.join(". ")
    end
  end

  # El proveedor nos regresó dinero de este pago (todo o una parte).
  def refund
    payment = SupplierPayment.find(params[:id])
    r = payment.refunds.new(user: current_user, amount: params[:amount].to_s.tr(",", ".").presence,
                            returned_to: params[:returned_to].to_s, reason: params[:reason].to_s)
    if r.save
      PacoBot.refunded(r, base_url: request.base_url)
      donde = r.returned_to == "sobres" ? " Mete el dinero en el sobre #{r.envelope_codes}." : (r.returned_to == "efectivo" ? " Entra a la caja: cuéntalo en el corte." : "")
      redirect_to proveedores_path, notice: "Devolución registrada: #{payment.supplier} nos regresó $#{format('%.2f', r.amount)} (#{r.returned_to_label.downcase}).#{donde}"
    else
      redirect_to proveedores_path, alert: r.errors.full_messages.join(". ")
    end
  end

  def annul_refund
    r = SupplierRefund.find(params[:refund_id])
    if r.annul!(by: current_user, reason: params[:reason])
      redirect_to proveedores_path, notice: "Devolución anulada: $#{format('%.2f', r.amount)} de #{r.supplier} ya no cuenta."
    else
      redirect_to proveedores_path, alert: r.errors.full_messages.join(". ")
    end
  end

  # "Ligar entradas": corregir qué entradas de Llegó mercancía cubre un pago.
  def ligar
    @payment = SupplierPayment.includes(:user, entradas: :ingredient).find(params[:id])
    return redirect_to(proveedores_path, alert: "Ese pago está anulado.") if @payment.annulled?
    return redirect_to(proveedores_path, alert: CUT_NOT_LINKABLE) if @payment.consignment_cut
    candidates = InventoryMovement.payable_entradas(since: UNPAID_WINDOW.ago).includes(:ingredient).order(:created_at).reject { |e| SupplierTerms.consigna?(e.supplier) }
    @linked = @payment.entradas.sort_by(&:created_at)
    @same, @others = candidates.partition { |e| e.supplier_key == @payment.supplier_key }
  end

  def relink
    payment = SupplierPayment.find(params[:id])
    return redirect_to(proveedores_path, alert: "Ese pago está anulado.") if payment.annulled?
    return redirect_to(proveedores_path, alert: CUT_NOT_LINKABLE) if payment.consignment_cut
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

  def usd_notice(payment)
    text = " Se dieron US$#{format('%.2f', payment.usd_paid)}"
    text += payment.usd_from_envelopes? ? " de los sobres (#{payment.envelope_codes})." : " de la caja."
    text += " Mete a la caja el cambio: $#{format('%.2f', payment.usd_change)} en pesos." if payment.usd_change.positive?
    text
  end

  def load_lists
    today = SupplierPayment.live.where(created_at: Time.current.all_day)
    @today_total = today.sum(:amount)
    @today_count = today.count
    @today_cash = today.where(paid_with: "efectivo").sum(:amount)
    @today_envelopes = today.where(paid_with: "sobres").sum(:amount)
    @today_usd = today.where(paid_with: SupplierPayment::USD_WITH).sum(:usd_paid)
    @today_refunds = SupplierRefund.live.where(created_at: Time.current.all_day).sum(:amount)
    @week = EnvelopeWeek.current
    @envelopes = CashCount.open_envelopes
    @usd_envelopes = CashCount.open_usd_envelopes
    @drawer = Cash::Drawer.new
    @suppliers = SupplierPayment.supplier_suggestions.reject { |s| SupplierTerms.consigna?(s) }
    @accounts = ConsignmentAccount.all
    @payments = SupplierPayment.recent.includes(:user, :paid_with_changed_by, :annulled_by_user, { envelope_draws: :cash_count }, { refunds: %i[user annulled_by_user] }, { entradas: :ingredient }, :consignment_cut, photo_attachment: :blob).limit(40)
    @selected_entradas = Array(params[:entrada_ids]).map(&:to_i) + Array(params[:ticket_ids]).map { |id| "t#{id.to_i}" } +
                         Array(params[:return_ids]).map { |id| "r#{id.to_i}" }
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
    # Mercancía regresada: resta de lo que se le paga, solo si algo se le debe.
    owed_keys = @unpaid.map { |u| u[:key] }.uniq
    @unpaid += SupplierReturn.pending.includes(:ingredient).order(:created_at).select { |r| owed_keys.include?(r.supplier_key) }.map do |r|
      { id: "r#{r.id}", return: true, key: r.supplier_key, supplier: r.supplier,
        label: "↩️ Se regresó: #{r.label}", cost: -r.value.to_f, date: r.created_at.in_time_zone.strftime("%d/%m %H:%M") }
    end
  end
end
