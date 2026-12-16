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

  # Recién llegó mercancía con pago pendiente.
  def new_debt(ticket, base_url: nil)
    return if url.blank?
    owed = ticket.owed
    return unless owed.positive?
    total = ArrivalTicket.debts.find { |d| SupplierPayment.normalize(d[:supplier]) == SupplierPayment.normalize(ticket.supplier) }&.dig(:total) || owed
    items = ticket.unpaid_entradas.map(&:entrada_label).join(", ").truncate(180)
    text = +"🧾 *Nueva deuda con #{ticket.supplier}*: #{money(owed)}"
    text << "\nRecibió #{ticket.user&.name || 'alguien'} · #{items}"
    text << "\nEn total le debemos #{money(total)} a #{ticket.supplier}." if total > owed
    text << "\n<#{base_url}/deudas|Ver deudas>" if base_url.present?
    SlackNotifier.post_later(text, url: url)
  rescue StandardError => e
    Rails.logger.error("[buro] new_debt #{e.class}: #{e.message}")
  end

  # El resumen del día.
  def daily_text(debts = ArrivalTicket.debts, today: Date.current)
    return "✅ *Buró de Crédito* · Hoy no le debemos a nadie." if debts.empty?

    total = debts.sum { |d| d[:total] }
    lines = [ "📒 *Buró de Crédito* · Le debemos #{money(total)} a #{debts.size} #{debts.size == 1 ? 'proveedor' : 'proveedores'}" ]
    debts.each do |d|
      days = (today - d[:oldest].to_date).to_i
      lines << "• *#{d[:supplier]}*: #{money(d[:total])} · #{d[:tickets].size} #{d[:tickets].size == 1 ? 'ticket' : 'tickets'} · #{age(days)}#{' ⚠️' if days >= 7}"
      d[:tickets].first(MAX_TICKETS).each do |r|
        t = r[:ticket]
        lines << "      #{t.created_at.in_time_zone.strftime('%d/%m')} · #{money(r[:owed])} · #{r[:entradas].map { |e| e.ingredient.name }.uniq.join(', ').truncate(70)}"
      end
      lines << "      y #{d[:tickets].size - MAX_TICKETS} más" if d[:tickets].size > MAX_TICKETS
    end
    base = Setting.get("public_base_url").to_s.chomp("/")
    lines << "<#{base}/deudas|Ver deudas en el POS>" if base.present?
    lines.join("\n")
  end

  # Lo llama el scheduler cada minuto (DailyStockReport.tick).
  def tick(now: Time.zone.now)
    return if url.blank? || !Setting.get(ENABLED_KEY)
    return if now.hour < Setting.get(HOUR_KEY).to_i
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
