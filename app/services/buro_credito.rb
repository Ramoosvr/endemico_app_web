# Buró de Crédito: a quién le debemos.
#   - Al instante: cuando en Llegó mercancía se elige "Pago pendiente".
#   - Cada día (hora en Ajustes): la lista de proveedores a los que se les debe,
#     cuánto y desde cuándo. Si no se le debe a nadie, también lo dice.
# Usa su propio webhook (Ajustes → Slack); sin él, el de Paco.
# Nunca bloquea una entrada: los errores solo se registran.
module BuroCredito
  module_function

  URL_KEY = "buro_webhook_url".freeze
  HOUR_KEY = "buro_hour".freeze
  ENABLED_KEY = "buro_enabled".freeze
  SENT_KEY = "buro_sent_on".freeze
  MAX_TICKETS = 4

  def own_url = SlackNotifier.own_url(URL_KEY)
  def url = own_url || PacoBot.url
  def configured? = url.present?

  # Recién llegó mercancía con pago pendiente o a consigna.
  def new_debt(ticket, base_url: nil)
    return if url.blank?
    owed = ticket.owed
    return unless owed.positive?
    total = ArrivalTicket.debts.find { |d| SupplierPayment.normalize(d[:supplier]) == SupplierPayment.normalize(ticket.supplier) }&.dig(:total) || owed
    items = ticket.unpaid_entradas.map(&:entrada_label).join(", ").truncate(180)
    if ticket.consignment?
      text = +"📦 *Entrega a consigna de #{ticket.supplier}*: #{money(owed)}"
      text << "\nRecibió #{ticket.user&.name || 'alguien'} · #{items}"
      sold = ConsignmentAccount.find(ticket.supplier)&.total.to_d
      text << "\nSolo se paga lo que se venda. Vendido por pagar el #{SupplierTerms.day_name(ticket.supplier)}: #{money(sold)}."
    else
      text = +"🧾 *Nueva deuda con #{ticket.supplier}*: #{money(owed)}"
      text << "\nRecibió #{ticket.user&.name || 'alguien'} · #{items}"
      text << "\nEn total le debemos #{money(total)} a #{ticket.supplier}." if total > owed
    end
    text << "\n<#{base_url}/deudas|Ver deudas>" if base_url.present?
    SlackNotifier.post_later(text, url: url)
  rescue StandardError => e
    Rails.logger.error("[buro] new_debt #{e.class}: #{e.message}")
  end

  # Se le regresó mercancía a un proveedor.
  def returned(ret)
    return if url.blank?
    debt = ArrivalTicket.debts.find { |d| SupplierPayment.normalize(d[:supplier]) == ret.supplier_key }
    text = +"↩️ *Se regresó a #{ret.supplier}*: #{ret.label} (#{money(ret.value)})"
    text << "\nSe lo llevó #{ret.handed_to} · Registró #{ret.user.name}"
    text << if SupplierTerms.consigna?(ret.supplier) then "\nEsas piezas no se le pagan."
    else (debt ? "\nSe descuenta de su pago: quedan #{money(debt[:total])} por pagarle." : "\nQueda pendiente que lo repongan o regresen el dinero.")
    end
    SlackNotifier.post_later(text, url: url)
  rescue StandardError => e
    Rails.logger.error("[buro] returned #{e.class}: #{e.message}")
  end

  # Lo que se les regresó a proveedores a los que no se les debe nada.
  def pending_return_lines(debts)
    keys = debts.map { |d| SupplierPayment.normalize(d[:supplier]) }
    SupplierReturn.pending_by_supplier.except(*keys).reject { |k, _| SupplierTerms.consigna?(k) }.values.map do |list|
      "↩️ *#{list.first.supplier}* nos debe #{list.map(&:label).join(', ')} (#{money(list.sum(&:value))})"
    end
  end

  # El resumen del día.
  def daily_text(debts = ArrivalTicket.debts, today: Date.current)
    back = pending_return_lines(debts)
    return [ "✅ *Buró de Crédito* · Hoy no le debemos a nadie.", *back ].join("\n") if debts.empty?

    total = debts.sum { |d| d[:total] }
    lines = [ "📒 *Buró de Crédito* · Le debemos #{money(total)} a #{debts.size} #{debts.size == 1 ? 'proveedor' : 'proveedores'}" ]
    debts.each do |d|
      days = (today - d[:oldest].to_date).to_i
      if d[:consigna]
        # A consigna no está atrasada: se paga el día de corte.
        lines << "• *#{d[:supplier]}* 📦 a consigna: #{money(d[:total])} de lo vendido · se paga el #{SupplierTerms.day_name(d[:supplier])}"
        next
      end
      lines << "• *#{d[:supplier]}*: #{money(d[:total])} · #{d[:tickets].size} #{d[:tickets].size == 1 ? 'ticket' : 'tickets'} · #{age(days)}#{' ⚠️' if days >= 7}"
      d[:tickets].first(MAX_TICKETS).each do |r|
        t = r[:ticket]
        what = t.opening_balance? ? t.owed_label : r[:entradas].map { |e| e.ingredient.name }.uniq.join(", ")
        lines << "      #{t.created_at.in_time_zone.strftime('%d/%m')} · #{money(r[:owed])} · #{what.truncate(70)}"
      end
      lines << "      y #{d[:tickets].size - MAX_TICKETS} más" if d[:tickets].size > MAX_TICKETS
    end
    lines.concat(back)
    base = Setting.get("public_base_url").to_s.chomp("/")
    lines << "<#{base}/deudas|Ver deudas en el POS>" if base.present?
    lines.join("\n")
  end

  # ── Día de corte de los proveedores a consigna ──

  CONSIGNA_SENT_KEY = "buro_consigna_sent_on".freeze

  # Los proveedores a consigna a los que hoy toca pagar (y se les debe algo).
  def consigna_due(debts = ArrivalTicket.debts, today: Date.current)
    debts.select { |d| d[:consigna] && SupplierTerms.consigna_due?(d[:supplier], today) }
  end

  # Tabla: Proveedor | Vendido | A pagar, etiquetando a los encargados.
  def consigna_payload(due, today: Date.current)
    mentions = Setting.get("roz_mentions").to_s.strip
    title = "💰 *Hoy es #{SupplierTerms::DAYS[today.wday]}: toca pagar a consigna* #{mentions}".strip
    t = [ [ "Proveedor", "Vendido", "A pagar" ].map { |h| StockAlert.bold_cell(h) } ]
    due.each do |d|
      what = d[:account]&.lines.to_a.select { |l| l.to_pay.positive? }.map { |l| "#{ConsignmentAccount.fmt(l.to_pay)} #{l.ingredient.name}" }.join(", ").presence || "—"
      t << [ StockAlert.name_cell(d[:supplier], bold: true), StockAlert.text_cell(what), StockAlert.text_cell(money(d[:total])) ]
    end
    total = due.sum { |d| d[:total] }
    t << [ StockAlert.bold_cell("Total"), StockAlert.text_cell(""), StockAlert.bold_cell(money(total)) ] if due.size > 1
    base = Setting.get("public_base_url").to_s.chomp("/")
    foot = "Cuenten lo que queda y regístrenlo en Pago a proveedores → Corte."
    foot = "#{foot} <#{base}/proveedores|Abrir Pago a proveedores>" if base.present?
    blocks = [ StockAlert.section(title),
               { type: "table", column_settings: [ { is_wrapped: true }, { is_wrapped: true }, { align: "right" } ], rows: t },
               { type: "context", elements: [ { type: "mrkdwn", text: foot } ] } ]
    text = ([ title ] + due.map { |d| "• *#{d[:supplier]}*: #{money(d[:total])}" } + [ foot ]).join("\n")
    { text: text, blocks: blocks }
  end

  def consigna_tick(now)
    day = now.to_date.iso8601
    return unless SupplierTerms.all.values.any? { |t| t["type"] == "consigna" && t["day"].to_i == now.wday }
    return if Setting.get(CONSIGNA_SENT_KEY).to_s == day
    due = consigna_due(today: now.to_date)
    return if due.empty?
    Setting.find_or_create_by!(key: CONSIGNA_SENT_KEY) { |s| s.value = "" }
    claimed = Setting.where(key: CONSIGNA_SENT_KEY).where("value IS NULL OR value <> ?", day)
                     .update_all(value: day, updated_at: Time.current)
    return unless claimed == 1

    p = consigna_payload(due, today: now.to_date)
    error = SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: url)
    if error
      Rails.logger.error("[buro] consigna #{error}")
      Setting.where(key: CONSIGNA_SENT_KEY).update_all(value: "")
    end
  rescue StandardError => e
    Rails.logger.error("[buro] consigna_tick #{e.class}: #{e.message}")
  end

  # Lo llama el scheduler cada minuto (DailyStockReport.tick).
  def tick(now: Time.zone.now)
    return if url.blank? || !Setting.get(ENABLED_KEY)
    return if now.hour < Setting.get(HOUR_KEY).to_i
    consigna_tick(now)
    day = now.to_date.iso8601
    Setting.find_or_create_by!(key: SENT_KEY) { |s| s.value = "" }
    claimed = Setting.where(key: SENT_KEY).where("value IS NULL OR value <> ?", day)
                     .update_all(value: day, updated_at: Time.current)
    return unless claimed == 1

    error = SlackNotifier.post(daily_text(today: now.to_date), url: url)
    if error
      Rails.logger.error("[buro] #{error}")
      Setting.where(key: SENT_KEY).update_all(value: "") # reintenta el siguiente minuto
    end
  end

  def age(days)
    case days
    when 0 then "desde hoy"
    when 1 then "desde ayer"
    else "hace #{days} días"
    end
  end

  def money(x)
    "$#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', x.to_d))}"
  end
end
