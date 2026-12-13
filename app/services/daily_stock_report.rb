# metribot: every morning (6:00 by default) Slack gets the stock estimate
# for the day, laid out with Slack blocks:
#   Debe haber hoy = lo que se usa ese día de la semana (promedio de las
#   últimas 4 semanas de ese mismo día) + el mínimo.
# At 13:00 (by default) a second one covers the tarde shift: the same metric
# counting only what is used from 14:00 on, against the stock left by then.
# "Reponer hoy" goes as one table (Insumo | Tienda | Hay | Falta); what is covered is only counted.
#
# Sent by a small in-process scheduler (no job server needed): each minute it
# checks whether it is past the hour in Ajustes and today's report was not
# sent yet. The day is claimed in the database first, so it is sent once even
# with several app processes. Nothing here can stop sales: errors are logged.
module DailyStockReport
  SENT_KEY = "daily_report_sent_on".freeze
  # Each report: when it goes out, what part of the day it estimates.
  SHIFTS = {
    manana: { sent_key: SENT_KEY, hour_key: "daily_report_hour", enabled_key: "daily_report_enabled",
              hours: nil, title: "Estimado de stock", when: "hoy" },
    tarde:  { sent_key: "afternoon_report_sent_on", hour_key: "afternoon_report_hour", enabled_key: "afternoon_report_enabled",
              hours: 14..23, title: "Turno de la tarde", when: "en la tarde" }
  }.freeze
  DIAS = %w[domingo lunes martes miércoles jueves viernes sábado].freeze
  MESES = %w[_ ene feb mar abr may jun jul ago sep oct nov dic].freeze
  MAX_SHORT = 20

  module_function

  # The day's numbers: [rows that need restocking, rows covered, basis text]
  def rows_for(date, shift: :manana)
    hours = SHIFTS.fetch(shift)[:hours]
    tramo = hours ? " de #{hours.first}:00 en adelante" : ""
    usage = Inventory::Usage.weekday(date.wday, hours: hours)
    dia = DIAS[date.wday]
    dia += "s" unless dia.end_with?("s")
    basis = "lo que se usa los #{dia}#{tramo} (últimas 4 semanas)"
    if usage.empty?
      usage = Inventory::Usage.daily(hours: hours)
      basis = "el promedio diario#{tramo} de las últimas 4 semanas"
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

  # { text:, blocks: } for Slack: one table with what is missing
  # (Insumo | Tienda | Hay | Falta), what is bought first by tienda, then what
  # is made in Preparación. What is covered is only counted, not listed, so
  # the message stays short.
  def payload(date: Time.zone.today, shift: :manana)
    cfg = SHIFTS.fetch(shift)
    short, ok, basis = rows_for(date, shift: shift)
    day = "#{DIAS[date.wday].capitalize} #{date.day} #{MESES[date.month]}"
    icon = shift == :tarde ? "🌇" : "📦"
    title = "#{icon} #{cfg[:title]} · #{day}"
    blocks = [ { type: "header", text: { type: "plain_text", text: title, emoji: true } } ]

    if short.empty? && ok.empty?
      blocks << section("Todavía no hay insumos con consumo ni mínimo para estimar.")
      return { text: title, blocks: blocks }
    end

    alcanza = shift == :tarde ? "Todo alcanza para la tarde" : "Todo alcanza para hoy"
    if short.empty?
      blocks << section(":white_check_mark: *#{alcanza}* (#{ok.size} insumos).")
      blocks << context("Debe haber = #{basis} + el mínimo")
      return { text: "#{title} — #{alcanza}", blocks: blocks }
    end

    falta = shift == :tarde ? "Hace falta para la tarde" : "Reponer hoy"
    prep_ids = preparation_ids
    preparar, comprar = short.partition { |r| prep_ids.include?(r[:ing].id) }
    comprar = comprar.sort_by { |r| [ StockAlert.tienda(r[:ing]) ? 0 : 1, tienda_de(r[:ing]).downcase, r[:ing].name.downcase ] }
    rows = (comprar.map { |r| [ r, tienda_de(r[:ing]) ] } + preparar.map { |r| [ r, "Preparar" ] }).first(MAX_SHORT)

    blocks << section(":clipboard: *#{falta}* · #{short.size} #{short.size == 1 ? 'insumo' : 'insumos'}" \
                      "   ·   :white_check_mark: alcanzan #{ok.size}")
    header = %w[Insumo Tienda Hay Falta].map { |h| StockAlert.bold_cell(h) }
    table = [ header ] + rows.map do |r, tienda|
      i = r[:ing]
      [ StockAlert.name_cell(i.name), StockAlert.text_cell(tienda),
        StockAlert.text_cell(qty(r[:stock], i)), StockAlert.text_cell(falta(r)) ]
    end
    blocks << { type: "table", column_settings: [ { is_wrapped: true }, { is_wrapped: true }, { align: "right" }, { align: "right" } ],
                rows: table }
    notes = [ "Debe haber = #{basis} + el mínimo" ]
    notes << "…y #{short.size - MAX_SHORT} más en Métricas" if short.size > MAX_SHORT
    blocks << context(notes.join("  ·  "))

    lines = rows.map { |r, tienda| "- #{r[:ing].name} (#{tienda}): faltan #{falta(r)}" }
    { text: ([ "#{title} — #{falta}" ] + lines).join("\n"), blocks: blocks }
  end

  # What is missing; pieces are whole ("2.6 pza" -> "3 pza").
  def falta(r)
    n = r[:need] - r[:stock]
    n = n.ceil if r[:ing].unit == "pza"
    qty(n, r[:ing])
  end

  def tienda_de(ing) = StockAlert.tienda(ing) || "Sin tienda"

  # What is made in-house (only the aderezos): ADEREZOS section, a recipe in
  # Preparación, or "Preparacion" as the store. Everything else is bought.
  def preparation_ids
    Ingredient.active.where("LOWER(section) LIKE ? OR LOWER(supplier) LIKE ?", "%aderez%", "%prepar%")
              .or(Ingredient.active.where(id: PreparationLine.select(:output_ingredient_id)))
              .pluck(:id).to_set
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
  def message(date: Time.zone.today, shift: :manana)
    payload(date: date, shift: shift)[:text]
  end

  # Sends it now. Returns nil when it worked, or the error text.
  def deliver(date: Time.zone.today, shift: :manana)
    p = payload(date: date, shift: shift)
    SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: SlackNotifier.metribot_url)
  end

  def enabled?(shift = :manana) = Setting.get(SHIFTS.fetch(shift)[:enabled_key])
  def hour(shift = :manana) = Setting.get(SHIFTS.fetch(shift)[:hour_key]).to_i.clamp(0, 23)

  # One check of the scheduler: sends each report of today that is due.
  def tick(now: Time.zone.now)
    return if SlackNotifier.metribot_url.blank?
    SHIFTS.each_key { |shift| tick_shift(shift, now) }
  end

  def tick_shift(shift, now)
    return unless enabled?(shift)
    return if now.hour < hour(shift)
    # The tarde one is only useful before that shift ends.
    return if shift == :tarde && now.hour >= 20
    key = SHIFTS.fetch(shift)[:sent_key]
    today = now.to_date.iso8601
    Setting.find_or_create_by!(key: key) { |s| s.value = "" }
    claimed = Setting.where(key: key).where("value IS NULL OR value <> ?", today).update_all(value: today, updated_at: Time.current)
    return unless claimed == 1

    error = deliver(date: now.to_date, shift: shift)
    if error
      Rails.logger.error("[metribot] #{shift}: #{error}")
      Setting.where(key: key).update_all(value: "") # reintenta en el siguiente minuto
    else
      Rails.logger.info("[metribot] estimado #{shift} enviado #{today}")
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
