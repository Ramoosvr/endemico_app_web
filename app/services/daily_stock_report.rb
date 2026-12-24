# Chef: every morning (6:00 by default) Slack gets what has to be prepared
# for the day (aderezos below what the day uses + mínimo, and how many
# prepared sandwiches there are). The estimate:
#   Debe haber hoy = lo que se usa ese día de la semana (promedio de las
#   últimas 4 semanas de ese mismo día) + el mínimo.
# At 13:00 (by default) a second one covers the tarde shift: the same metric
# counting only what is used from 14:00 on, against the stock left by then.
# Both lists tag whoever is on shift (Attendance::OnShift). The morning one waits
# for the first check-in, so there is someone to tag (see wait_for_shift?).
# What to buy is not here: Edna says what to order and ROZ follows it up.
# Roz.tick also runs from this scheduler.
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
  # La lista de la mañana espera a la primera checada, máximo estos minutos después de abrir.
  SHIFT_WAIT = 30.minutes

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
    # Lo que "por el momento ya no se pide ni se prepara" (pausa de ROZ, p. ej.
    # Crema de ajo desde el 18 dic) no sale en Remy ni en MiniGeorge.
    paused = Roz.paused_ids
    rows = Ingredient.active.filter_map do |ing|
      next if paused.include?(ing.id)
      today = usage[ing.id].to_d
      next if today.zero? && ing.min_stock.to_d.zero?
      { ing: ing, today: today, need: today + ing.min_stock.to_d, stock: ing.stock.to_d }
    end
    short, ok = rows.partition { |r| r[:stock] < r[:need] }
    short.sort_by! { |r| [ r[:ing].supplier.to_s.strip.downcase.presence || "~", r[:ing].name.downcase ] }
    ok.sort_by! { |r| [ -r[:today], r[:ing].name.downcase ] }
    [ short, ok, basis ]
  end

  # { text:, blocks: } for Slack (Chef): what has to be prepared today, as a
  # table (Insumo | Hay | Falta), plus how many prepared sandwiches there are.
  # Buying is not here: Edna says what to order and ROZ follows it up.
  # tag: true etiqueta a quienes están en turno si hay algo que preparar (las pruebas
  # desde Ajustes no etiquetan a nadie).
  def payload(date: Time.zone.today, shift: :manana, tag: false)
    cfg = SHIFTS.fetch(shift)
    short, _ok, basis = rows_for(date, shift: shift)
    prep_ids = preparation_ids
    rows = short.select { |r| prep_ids.include?(r[:ing].id) }.first(MAX_SHORT)
    day = "#{DIAS[date.wday].capitalize} #{date.day} #{MESES[date.month]}"
    cuando = shift == :tarde ? "para la tarde" : "hoy"
    title = "👨‍🍳 Qué preparar #{cuando} · #{day}"
    blocks = [ { type: "header", text: { type: "plain_text", text: title, emoji: true } } ]

    prepared = Product.where(batch_production: true).order(:name).to_a
    batches = prepared.map { |pr| "*#{pr.name}* preparados: #{pr.stock.to_i}" }
    if rows.empty?
      blocks << section(":white_check_mark: *No hace falta preparar aderezos #{cuando}.*")
    else
      blocks << section(":stew: *Preparar* · #{rows.size} #{rows.size == 1 ? 'cosa' : 'cosas'}")
      header = %w[Insumo Hay Falta].map { |h| StockAlert.bold_cell(h) }
      table = [ header ] + rows.map do |r|
        [ StockAlert.name_cell(r[:ing].name), StockAlert.text_cell(qty(r[:stock], r[:ing])), StockAlert.text_cell(falta(r)) ]
      end
      blocks << { type: "table", column_settings: [ { is_wrapped: true }, { align: "right" }, { align: "right" } ], rows: table }
    end
    blocks << section(":sandwich: #{batches.join('  ·  ')}") if batches.any?
    pending = rows.any? || prepared.any? { |pr| pr.stock.to_i <= StockAlert::BATCH_LOW }
    who = StockAlert.shift_line if tag && pending
    blocks << section(who) if who
    blocks << context("Debe haber = #{basis} + el mínimo")

    lines = rows.map { |r| "- #{r[:ing].name}: faltan #{falta(r)}" } + batches + [ who ].compact
    { text: ([ title ] + lines).join("\n"), blocks: blocks }
  end

  # What is missing; pieces are whole ("2.6 pza" -> "3 pza").
  def falta(r)
    n = r[:need] - r[:stock]
    n = n.ceil if r[:ing].unit == "pza"
    qty(n, r[:ing])
  end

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
  def deliver(date: Time.zone.today, shift: :manana, tag: false)
    p = payload(date: date, shift: shift, tag: tag)
    SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: SlackNotifier.chef_url)
  end

  def enabled?(shift = :manana) = Setting.get(SHIFTS.fetch(shift)[:enabled_key])
  def hour(shift = :manana) = Setting.get(SHIFTS.fetch(shift)[:hour_key]).to_i.clamp(0, 23)

  # One check of the scheduler: sends each report of today that is due.
  def tick(now: Time.zone.now)
    # Cada bot por separado: si uno falla, los demás siguen.
    safely("roz") { Roz.tick(now: now) }
    safely("corte") { CorteBot.tick(now: now) }
    safely("vision") { ChecadorBot.tick(now: now) }
    safely("reporte") { SalesReport::Sender.tick(now: now) }
    safely("almacen") { Almacen::Bot.tick(now: now) }
    safely("buro") { BuroCredito.tick(now: now) }
    safely("minigeorge") { MiniGeorge.tick(now: now) }
    return if SlackNotifier.chef_url.blank?
    SHIFTS.each_key { |shift| safely("remy #{shift}") { tick_shift(shift, now) } }
  end

  def safely(name)
    yield
  rescue StandardError => e
    Rails.logger.error("[metribot] #{name}: #{e.class}: #{e.message}")
  end

  def tick_shift(shift, now)
    return unless enabled?(shift)
    return if now.hour < hour(shift)
    # The tarde one is only useful before that shift ends.
    return if shift == :tarde && now.hour >= 20
    return if shift == :manana && wait_for_shift?(now)
    key = SHIFTS.fetch(shift)[:sent_key]
    today = now.to_date.iso8601
    Setting.find_or_create_by!(key: key) { |s| s.value = "" }
    claimed = Setting.where(key: key).where("value IS NULL OR value <> ?", today).update_all(value: today, updated_at: Time.current)
    return unless claimed == 1

    error = deliver(date: now.to_date, shift: shift, tag: true)
    if error
      Rails.logger.error("[metribot] #{shift}: #{error}")
      Setting.where(key: key).update_all(value: "") # reintenta en el siguiente minuto
    else
      Rails.logger.info("[metribot] estimado #{shift} enviado #{today}")
    end
  end

  # true mientras nadie haya checado: hasta 30 min después de la entrada del turno
  # (6:30; domingo 10:30) o de la hora de Ajustes, si es más tarde.
  def wait_for_shift?(now)
    day = now.to_date
    due = Time.zone.local(day.year, day.month, day.day, hour(:manana))
    limit = [ due, AttendancePunch.scheduled_start("manana", day) ].max + SHIFT_WAIT
    now < limit && Attendance::OnShift.mentions(now).nil?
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
