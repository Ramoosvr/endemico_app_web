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
  # Diego (14/12): latas (chipotle) caducan a más de 3 años; arriba de esto casi seguro es un error.
  MAX_EXPIRY_YEARS = 6

  before_action :require_admin!, only: %i[anular anular_ticket diferencias conciliar_precio]
  DIFF_PERIODS = [ 7, 30, 90 ].freeze

  def index
    @catalog = catalog
    @selected_section = params[:seccion].presence
    @entries = InventoryMovement.where(kind: "compra").where("quantity > 0")
                                .recent.includes(:ingredient, :user, { supplier_payment: :user }, arrival_ticket: { photo_attachment: :blob }).limit(40)
    @annulled = annulled_ids
    @suppliers = SupplierPayment.supplier_suggestions
    @open_payments = SupplierPayment.open_payments.map { |p| { id: p.id, key: p.supplier_key, label: p.open_label } }
    @supplier_terms = SupplierTerms.for_js
    @envelopes = CashCount.open_envelopes
    @usd_envelopes = CashCount.open_usd_envelopes
    @drawer = Cash::Drawer.new
    @matriz_sections = Ingredient.matriz_sections
  end

  # Historial completo de tickets de "Llegó mercancía": uno por fila, con su
  # foto, total y estado de pago. Filtra por fechas (default: mes actual) y proveedor.
  def tickets
    @from = parse_day(params[:from]) || Date.current.beginning_of_month
    @to   = parse_day(params[:to])   || Date.current
    @supplier = params[:proveedor].to_s.strip
    @annulled = annulled_ids

    scope = ArrivalTicket.where(opening_balance: false, created_at: @from.beginning_of_day..@to.end_of_day)
    scope = scope.where("supplier LIKE ?", "%#{ArrivalTicket.sanitize_sql_like(@supplier)}%") if @supplier.present?
    @tickets = scope.includes(:user, { supplier_payment: :user }, { entradas: :ingredient }, photo_attachment: :blob)
                    .order(created_at: :desc, id: :desc)

    live = @tickets.select { |t| t.annulled_at.nil? }
    @total = live.sum { |t| ticket_total(t) }
    @owed  = live.sum { |t| t.owed(@annulled) }
    @suppliers = ArrivalTicket.where(opening_balance: false).distinct.order(:supplier).pluck(:supplier)
  end
  helper_method :ticket_total

  # "No está en la lista": el barista da de alta el insumo con los datos de
  # Matriz → Inventario. El código sale solo de la sección (assign_pos_code) y
  # la sincronización lo pega en Matriz en esa sección. Stock 0: lo que llegó
  # se suma con el ticket.
  def insumo_nuevo
    n = params.permit(:section, :name, :brand, :package_size, :unit, :package_price, :min_stock, :supplier, :alternate_of_id)
    section = Ingredient.matriz_sections.find { |sec| sec.casecmp?(n[:section].to_s.strip) }
    size = number(n[:package_size])
    price = number(n[:package_price])
    min = n[:min_stock].present? ? number(n[:min_stock]) : 0
    errors = []
    errors << "Elige la sección del inventario" unless section
    errors << "Escribe el artículo" if n[:name].to_s.strip.blank?
    errors << "Escribe la marca (o \"Sin marca\")" if n[:brand].to_s.strip.blank?
    errors << "Escribe cuánto trae el paquete" unless size&.positive?
    errors << "Escribe el precio del paquete" unless price&.positive?
    errors << "Escribe dónde se compra" if n[:supplier].to_s.strip.blank?
    errors << "Revisa el mínimo" if min.nil? || min.negative?
    return render(json: { error: errors.join(". ") + "." }, status: :unprocessable_entity) if errors.any?

    ing = Ingredient.new(name: n[:name].to_s.squish.truncate(80, omission: ""), brand: n[:brand].to_s.squish.truncate(60, omission: ""),
                         section: section, section_position: Ingredient.active.where(section: section).minimum(:section_position) || 0,
                         unit: n[:unit].to_s.presence_in(Ingredient::UNITS) || "pza", package_size: size, package_unit: n[:unit],
                         package_count: 1, package_price: price, cost_per_unit: (price / size).round(6),
                         supplier: n[:supplier].to_s.squish.truncate(80, omission: ""), min_stock: min, category: "otros", stock: 0,
                         # Diego (14 dic): "misma cosa, otra marca" (Yogurt oikos → Kirkland).
                         alternate_of_id: n[:alternate_of_id].presence)
    return render(json: { error: ing.errors.full_messages.join(". ") }, status: :unprocessable_entity) unless ing.save

    ing.reload
    Rails.logger.info("[entradas] insumo nuevo #{ing.external_id} #{ing.name}#{" (marca alterna de #{ing.alternate_of.external_id})" if ing.alternate?} por #{current_user.name}")
    render json: { section: ing.section_label,
                   item: { id: ing.id, name: ing.name, brand: brand_of(ing), unit: ing.unit, stock: 0,
                           package: package_size(ing)&.to_f, renew: nil, supplier: StockAlert.tienda(ing),
                           unit_cost: ing.effective_unit_cost.to_f, code: ing.external_id, expires: ing.expires?, alt: ing.alternate_of_id } }, status: :created
  end

  # Admin: anula todo un ticket (cada insumo como en "Anular") y lo saca del pago.
  def anular_ticket
    ticket = ArrivalTicket.live.find_by(id: params[:id])
    return redirect_to(entradas_path, alert: "Ese ticket no se puede anular (o ya estaba anulado).") if ticket.nil?

    if ticket.entradas.any? { |e| e.consignment_settled_qty.to_d.positive? }
      return redirect_to(entradas_path, alert: "Parte de ese ticket ya se pagó en un corte a consigna. Primero anula ese pago en Proveedores.")
    end

    annulled = annulled_ids
    ArrivalTicket.transaction do
      ticket.entradas.includes(:ingredient).each do |entry|
        next if annulled.include?(entry.id) || !entry.quantity.positive?
        entry.ingredient.apply_movement!(-entry.quantity, kind: "compra", user: current_user, note: "#{ANNUL_NOTE}#{entry.id}")
        entry.update_columns(supplier_payment_id: nil)
      end
      ticket.update!(annulled_at: Time.current, supplier_payment: nil)
    end
    redirect_to entradas_path, notice: "Ticket de #{ticket.supplier} anulado: se restó del stock todo lo que traía."
  end

  # Un registro por ticket: uno o varios insumos del mismo proveedor y, en el
  # mismo paso, el pago (ya se pagó ahorita, ya estaba pagado o se paga después).
  def create
    supplier = params[:supplier].to_s.squish.truncate(80, omission: "")
    supplier = SupplierPayment.supplier_suggestions.find { |n| SupplierPayment.normalize(n) == SupplierPayment.normalize(supplier) } || supplier
    return back_with("Escribe a qué proveedor se le compró.") if supplier.blank?

    raw = params[:items].respond_to?(:values) ? params[:items].values : Array(params[:items])
    return back_with("Agrega al menos un insumo.") if raw.empty?
    return back_with("Son demasiados insumos en un solo registro (máximo 30).") if raw.size > 30

    items = []
    raw.each do |it|
      item, error = parse_item(it)
      return back_with(error, item&.dig(:ingredient)&.section_label) if error
      items << item
    end
    ids = items.map { |i| i[:ingredient].id }
    return back_with("Un insumo está dos veces en la lista: júntalo en uno.") if ids.uniq.size != ids.size

    # La foto del ticket es obligatoria (se toma con la cámara del iPad).
    return back_with("Escribe una nota del ticket (ej. llegó todo bien).") if params[:note].to_s.strip.blank?
    extra = params[:extra_cost].present? ? number(params[:extra_cost]) : 0
    return back_with("Revisa el monto de otros cargos.") if extra.nil? || extra.negative?
    ticket = current_user.arrival_tickets.new(supplier: supplier, note: params[:note].to_s.strip.truncate(120).presence,
                                              extra_cost: extra,
                                              extra_note: (params[:extra_note].to_s.squish.truncate(80).presence if extra.positive?))
    ticket.photo.attach(params[:photo]) if params[:photo].present?
    return back_with(ticket.errors.full_messages.join(". ")) unless ticket.valid?
    if extra.positive? && ticket.extra_note.blank?
      return back_with("Escribe de qué son los otros cargos (ej. envío).")
    end

    # Pago en el mismo paso.
    pay = params[:pay].to_s
    open = SupplierPayment.open_payments.select { |p| p.supplier_key == SupplierPayment.normalize(supplier) }
    earlier = open.find { |p| p.id.to_s == pay }
    new_payment = nil
    if pay == "ahora"
      new_payment = current_user.supplier_payments.new(
        supplier: supplier, paid_with: params[:paid_with].to_s,
        amount: params[:pay_amount].to_s.tr(",", ".").presence,
        envelope_picks: envelope_params,
        usd_paid: params[:usd_paid].to_s.tr(",", ".").presence,
        usd_envelope_picks: usd_envelope_params,
        description: items.map { |i| "#{fmt(i[:total])} #{i[:ingredient].unit} #{i[:ingredient].name}" }.join(", ").truncate(200)
      )
      return back_with(new_payment.errors.full_messages.join(". ")) unless new_payment.valid?
    elsif earlier.nil? && !%w[despues consigna].include?(pay)
      return back_with("Di si lo que llegó de #{supplier} ya se pagó, ya estaba pagado o quedó con pago pendiente.")
    end
    if pay != "consigna" && SupplierTerms.consigna?(supplier)
      return back_with("#{supplier} está a consigna: no se le paga al llegar. Se le paga lo vendido el #{SupplierTerms.day_name(supplier)}.")
    end
    if pay == "consigna" && !SupplierTerms.consigna?(supplier)
      return back_with("#{supplier} no está a consigna (Ajustes → Buró de Crédito). Elige otra forma de pago.")
    end
    ticket.consignment = (pay == "consigna")

    entries = []
    mermas = []
    returned = []
    Ingredient.transaction do
      payment = new_payment || earlier
      if new_payment
        new_payment.photo.attach(ticket.photo.blob) # la misma foto del ticket
        new_payment.save!
      end
      ticket.supplier_payment = payment
      ticket.save!
      items.each do |i|
        ing = i[:ingredient]
        Roz.record_arrival(ing, i[:total]) # antes de sumar: cuánto se había pedido
        if i[:taken].to_i.positive?
          r = SupplierReturn.new(ingredient: ing, user: current_user, quantity: i[:taken], handed_to: "#{ing.supplier}, al entregar nuevos")
          raise ActiveRecord::RecordInvalid, r unless r.register!
          returned << r
        end
        if i[:leftover_merma]
          Merma.create!(ingredient: ing, user: current_user, amount: ing.stock.to_d,
                        reason: "Pan anterior (llegó nuevo, se renueva cada #{ing.renew_every_days} días)")
          mermas << "#{fmt(ing.stock)} #{ing.unit} de #{ing.name}"
        end
        entries << ing.apply_movement!(i[:total], kind: "compra", user: current_user, note: i[:note].truncate(250),
                                       cost: i[:cost], supplier: supplier, supplier_payment: payment,
                                       arrival_ticket: ticket, expires_on: i[:expires_on])
      end
    end

    returned.each { |r| BuroCredito.returned(r) }
    # PEPS (14 dic): Matriz toma el último precio pagado (candado de 50%).
    entries.each { |e| Inventory::MatrizPrice.after_arrival!(e) }
    # Un pan nuevo (dona, bisquet…) sale solo en Pan dulce.
    entries.each { |e| Catalog::DailyBread.offer!(e.ingredient) }

    if new_payment
      PacoBot.payment(new_payment.reload, base_url: request.base_url)
    elsif earlier
      PacoBot.entradas_linked(entries, earlier.reload, ticket: ticket, base_url: request.base_url)
    else
      BuroCredito.new_debt(ticket.reload, base_url: request.base_url)
    end

    names = entries.map { |e| "+#{fmt(e.quantity)} #{e.ingredient.unit} #{e.ingredient.name}" }.join(", ")
    extra_txt = ticket.extra_cost.positive? ? " + #{ticket.extra_note} $#{fmt(ticket.extra_cost)}" : ""
    msg = [ "Listo (#{supplier}, $#{fmt(entries.sum { |e| e.cost.to_d } + ticket.extra_cost)}): #{names}#{extra_txt}." ]
    msg << "#{mermas.join(', ')} del anterior a merma." if mermas.any?
    msg << "#{returned.first.supplier} se llevó #{returned.map(&:label).join(', ')}: no se le pagan." if returned.any?
    msg << "Pago registrado: $#{fmt(new_payment.amount)} · #{new_payment.paid_with_label.sub(" (ventas de hoy)", "")}#{" · sobre #{new_payment.envelope_codes}" if new_payment.envelope_codes.present?}#{" · #{new_payment.usd_label}" if new_payment.usd?}." if new_payment
    msg << "Mete a la caja el cambio: $#{fmt(new_payment.usd_change)} en pesos." if new_payment&.usd_change.to_d.positive?
    msg << "Quedó en el pago de #{earlier.user&.name} ($#{fmt(earlier.amount)})." if earlier
    msg << "Queda con pago pendiente: se anotó en Deudas." if pay == "despues"
    msg << "A consigna: se le paga lo que se venda, el #{SupplierTerms.day_name(supplier)}. No se le paga ahorita." if pay == "consigna"
    diffs = entries.select(&:price_differs?)
    msg << "Precio distinto al del inventario: #{diffs.map { |e| "#{e.ingredient.name} #{e.price_diff_label}" }.join('; ')}." if diffs.any?
    # La pantalla se limpia y sale la ventana "Ticket guardado" (entrada_controller.js).
    flash[:ticket_saved] = { "supplier" => supplier, "total" => (entries.sum { |e| e.cost.to_d } + ticket.extra_cost).to_f }
    redirect_to entradas_path(seccion: items.last[:ingredient].section_label), notice: msg.join(" ")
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
    elsif review == "actualizar_matriz"
      # Aprobado por un admin: se escribe solo en Matriz, aunque brinque más de 50%.
      Inventory::MatrizPrice.approve!(entry, current_user) ||
        entry.update!(price_review: review, price_reviewed_at: Time.current, price_reviewed_by: current_user)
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
    if entry.consignment_settled_qty.to_d.positive?
      return redirect_to entradas_path, alert: "Parte de esa entrada ya se pagó en un corte a consigna. Primero anula ese pago en Proveedores."
    end

    entry.ingredient.apply_movement!(-entry.quantity, kind: "compra", user: current_user,
                                     note: "#{ANNUL_NOTE}#{entry.id}")
    entry.update_columns(supplier_payment_id: nil) # ya no cuenta para cuadrar el pago
    redirect_to entradas_path, notice: "Entrada anulada: −#{fmt(entry.quantity)} #{entry.ingredient.unit} de #{entry.ingredient.name}."
  end

  private

  # Lo que costó el ticket: sus insumos no anulados más los otros cargos (envío…).
  def ticket_total(ticket)
    ticket.entradas.select { |e| e.quantity.to_d.positive? && !@annulled.include?(e.id) }.sum { |e| e.cost.to_d } + ticket.extra_cost.to_d
  end

  def parse_day(value)
    Date.parse(value.to_s) if value.present?
  rescue ArgumentError
    nil
  end

  def back_with(alert, section = nil)
    redirect_to entradas_path(seccion: section.presence || params[:seccion].presence), alert: alert
  end

  # Un renglón del ticket. [item, nil] o [item_o_nil, error].
  def parse_item(it)
    it = it.respond_to?(:permit) ? it.permit(:ingredient_id, :section, :brand, :amount, :cost, :leftover, :taken, :expires_on).to_h.symbolize_keys : {}
    ing = Ingredient.active.find_by(id: it[:ingredient_id])
    if ing.nil? || ing.section_label != it[:section].to_s || brand_of(ing) != it[:brand].to_s
      return [ nil, "Elige sección, insumo y marca de las listas." ]
    end
    item = { ingredient: ing }
    if prepared_ids.include?(ing.id)
      return [ item, "#{ing.name} se prepara aquí: regístralo en Preparación, no en Llegó mercancía." ]
    end
    amount = number(it[:amount])
    return [ item, "Escribe cuánto llegó de #{ing.name}." ] if amount.nil? || amount <= 0 || amount > 1_000_000
    cost = number(it[:cost])
    return [ item, "Escribe cuánto se pagó por todo lo que llegó de #{ing.name}." ] if cost.nil? || cost <= 0
    return [ item, "El costo de #{ing.name} es demasiado alto. Revísalo." ] if cost > 100_000

    expires_on = nil
    if ing.expires?
      expires_on = (Date.iso8601(it[:expires_on].to_s) rescue nil)
      return [ item, "Escribe la fecha de caducidad de #{ing.name}." ] if expires_on.nil?
      return [ item, "#{ing.name} ya está caducado (#{expires_on.strftime('%d/%m/%Y')}): no se recibe." ] if expires_on < Date.current
      return [ item, "Revisa la caducidad de #{ing.name}: es más de #{MAX_EXPIRY_YEARS} años." ] if expires_on > Date.current + MAX_EXPIRY_YEARS.years
    end

    # Diego (14/12): todo se registra en la unidad de stock de Matriz
    # (columna J: g, ml o pza), nunca en paquetes.
    total = amount
    detail = "#{fmt(amount)} #{ing.unit}"
    note = [ "Llegó mercancía: #{detail}", params[:note].to_s.strip.presence ].compact.join(" · ")

    # Pan dulce (se renueva cada N días): lo que quedaba del pan anterior va a
    # merma si el barista lo dice. Se pregunta siempre que quede algo.
    leftover = ing.stock.to_d
    # A consigna: los viejos se los puede llevar el proveedor.
    taken = nil
    if SupplierReturn.consigna?(ing) && leftover >= 1
      taken = Integer(it[:taken].to_s, exception: false)
      return [ item, "Di cuántos de los #{fmt(leftover)} #{ing.name} que quedaban se llevó #{ing.supplier}." ] if taken.nil? || taken.negative? || taken > leftover
    end
    renews = ing.renews? && !SupplierReturn.consigna?(ing)
    if renews && leftover.positive? && !%w[merma sigue].include?(it[:leftover])
      return [ item, "Di qué pasa con #{fmt(leftover)} #{ing.unit} de #{ing.name} que quedaban." ]
    end
    [ item.merge(total: total, cost: cost, note: note, expires_on: expires_on, taken: taken, leftover_merma: renews && leftover.positive? && it[:leftover] == "merma"), nil ]
  end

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
            renew: (i.renew_every_days unless SupplierReturn.consigna?(i)), swap: (i.supplier.to_s.squish if SupplierReturn.consigna?(i)), supplier: StockAlert.tienda(i),
            unit_cost: i.effective_unit_cost.to_f, expires: i.expires?, alt: i.alternate_of_id,
            sachet: sachet_grams(i) }
        end
      }
    end
  end

  def brand_of(ingredient)
    b = ingredient.brand.to_s.strip
    b.blank? || b == "—" || b == "-" ? NO_BRAND : b
  end

  # Endulzantes (Diego, 21 dic): llegan en sobres o en bolsa a granel y
  # siempre se registran en gramos. Gramos de un sobre, para la pista.
  def sachet_grams(ingredient)
    size = ingredient.package_size.to_d
    return nil unless ingredient.unit == "g" && ingredient.section.to_s.match?(/ENDULZ/i) && size.positive? && size <= 10
    size.to_f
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
