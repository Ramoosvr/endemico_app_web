# metribot: every morning (6:00 by default) Slack gets the stock estimate
# for the day, laid out with Slack blocks:
#   Debe haber hoy = lo que se usa ese día de la semana (promedio de las
#   últimas 4 semanas de ese mismo día) + el mínimo.
# First "Reponer hoy" (one card each: what is missing, where to buy it),
# then a short list of what is covered.
#
# Sent by a small in-process scheduler (no job server needed): each minute it
# checks whether it is past the hour in Ajustes and today's report was not
# sent yet. The day is claimed in the database first, so it is sent once even
# with several app processes. Nothing here can stop sales: errors are logged.
module DailyStockReport
  SENT_KEY = "daily_report_sent_on".freeze
  DIAS = %w[domingo lunes martes miércoles jueves viernes sábado].freeze
  MESES = %w[_ ene feb mar abr may jun jul ago sep oct nov dic].freeze
  MAX_SHORT = 20
  MAX_OK = 15

  module_function

  # The day's numbers: [rows that need restocking, rows covered, basis text]
  def rows_for(date)
    usage = Inventory::Usage.weekday(date.wday)
    basis = "lo que se usa los #{DIAS[date.wday]} (últimas 4 semanas)"
    if usage.empty?
      usage = Inventory::Usage.daily
      basis = "el promedio diario de las últimas 4 semanas"
    end
    rows = Ingredient.active.filter_map do |ing|
      today = usage[ing.id].to_d
      next if today.zero? && ing.min_stock.to_d.zero?
      { ing: ing, today: today, need: today + ing.min_stock.to_d, stock: ing.stock.to_d }
    end
    short, ok = rows.partition { |r| r[:stock] < r[:need] }
    short.sort_by! { |r| [ r[:ing].supplier.to_s.strip.downcase.presence || "~", r[:ing].name.downcase ] }
    ok.sort_by! { |r| [ -r[:today], r[:ing].name.downcase ] }
    [ short, ok, basis ]
  end

  # { text:, blocks: } for Slack.
  def payload(date: Time.zone.today)
    short, ok, basis = rows_for(date)
    day = "#{DIAS[date.wday].capitalize} #{date.day} #{MESES[date.month]}"
    blocks = [
      { type: "header", text: { type: "plain_text", text: "📦 Estimado de stock · #{day}", emoji: true } },
      { type: "context", elements: [ { type: "mrkdwn", text: "*metribot* · Debe haber = #{basis} + el mínimo" } ] }
    ]

    if short.empty? && ok.empty?
      blocks << section("Todavía no hay insumos con consumo ni mínimo para estimar.")
      return { text: "Estimado de stock · #{day}", blocks: blocks }
    end

    blocks << { type: "divider" }
    if short.any?
      blocks << section(":warning: *Reponer hoy* · #{short.size} #{short.size == 1 ? 'insumo' : 'insumos'}")
      short.first(MAX_SHORT).each do |r|
        i = r[:ing]
        tienda = i.supplier.present? ? "🛒 #{i.supplier.strip}" : "🛒 _sin tienda_"
        blocks << section(
          "*#{i.name}*   #{tienda}\n" \
          "Faltan *#{qty(r[:need] - r[:stock], i)}*  ·  hay #{qty(r[:stock], i)} de #{qty(r[:need], i)}  ·  hoy se usan ~#{qty(r[:today], i)}"
        )
      end
      blocks << context("…y #{short.size - MAX_SHORT} más. Velos en Métricas.") if short.size > MAX_SHORT
    else
      blocks << section(":white_check_mark: *Todo alcanza para hoy.*")
    end

    used = ok.select { |r| r[:today].positive? }
    if used.any?
      blocks << { type: "divider" }
      lines = used.first(MAX_OK).map do |r|
        i = r[:ing]
        "✓  #{i.name}  —  hay #{qty(r[:stock], i)}  ·  hoy ~#{qty(r[:today], i)}"
      end
      blocks << section(":white_check_mark: *Alcanza* · #{ok.size}\n#{lines.join("\n")}")
      blocks << context("…y #{used.size - MAX_OK} más.") if used.size > MAX_OK
    end

    preview = short.any? ? "Reponer hoy: #{short.first(3).map { |r| r[:ing].name }.join(', ')}#{short.size > 3 ? '…' : ''}" : "Todo alcanza para hoy"
    { text: "📦 Estimado de stock · #{day} — #{preview}", blocks: blocks }
  end

  def section(text) = { type: "section", text: { type: "mrkdwn", text: text } }
  def context(text) = { type: "context", elements: [ { type: "mrkdwn", text: text } ] }

  # 2400 ml -> "2.4 l", 600 g -> "600 g", 10000 g -> "10 kg", 40 pza -> "40 pza".
  def qty(n, ing)
    n = n.to_d
    unit = ing.unit
    if %w[g ml].include?(unit) && n.abs >= 1000
      n /= 1000
      unit = unit == "g" ? "kg" : "l"
    end
    n = n.round(n.abs >= 100 ? 0 : 1)
    "#{StockAlert.fmt(n)} #{unit}"
  end

  # Plain text version (for logs / tools).
  def message(date: Time.zone.today)
    p = payload(date: date)
    p[:blocks].filter_map { |b| b.dig(:text, :text) || b.dig(:elements, 0, :text) }.join("\n")
  end

  # Sends it now. Returns nil when it worked, or the error text.
  def deliver(date: Time.zone.today)
    p = payload(date: date)
    SlackNotifier.post(p[:text], blocks: p[:blocks], url: SlackNotifier.metribot_url)
  end

  def enabled? = Setting.get("daily_report_enabled")
  def hour = Setting.get("daily_report_hour").to_i.clamp(0, 23)

  # One check of the scheduler: sends today's report if it is due.
  def tick(now: Time.zone.now)
    return unless enabled? && SlackNotifier.metribot_url.present?
    return if now.hour < hour
    today = now.to_date.iso8601
    Setting.find_or_create_by!(key: SENT_KEY) { |s| s.value = "" }
    claimed = Setting.where(key: SENT_KEY).where("value IS NULL OR value <> ?", today).update_all(value: today, updated_at: Time.current)
    return unless claimed == 1

    error = deliver(date: now.to_date)
    if error
      Rails.logger.error("[metribot] #{error}")
      Setting.where(key: SENT_KEY).update_all(value: "") # reintenta en el siguiente minuto
    else
      Rails.logger.info("[metribot] estimado enviado #{today}")
    end
  end

  def start_scheduler!
    return if @thread&.alive?
    @thread = Thread.new do
      Thread.current.name = "metribot"
      loop do
        sleep 60
        begin
          Rails.application.executor.wrap { tick }
        rescue StandardError => e
          Rails.logger.error("[metribot] #{e.class}: #{e.message}")
        end
      end
    end
  end
end
