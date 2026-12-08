# Every morning Slack gets the stock estimate for the day:
#   Debe haber hoy = lo que se usa ese día de la semana (promedio de las
#   últimas 4 semanas de ese mismo día) + el mínimo.
# First the insumos that don't reach it (reponer hoy), then the ones that do.
#
# Sent by a small in-process scheduler (no job server needed): each minute it
# checks whether it is past the hour in Ajustes and today's report was not
# sent yet. The day is claimed in the database first, so it is sent once even
# with several app processes. Nothing here can stop sales: errors are logged.
module DailyStockReport
  SENT_KEY = "daily_report_sent_on".freeze
  DIAS = %w[domingo lunes martes miércoles jueves viernes sábado].freeze
  MESES = %w[_ enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre].freeze
  MAX_OK_LINES = 12

  module_function

  def message(date: Time.zone.today)
    usage = Inventory::Usage.weekday(date.wday)
    basis = "lo que se usa los #{DIAS[date.wday]} (últimas 4 semanas)"
    if usage.empty?
      usage = Inventory::Usage.daily
      basis = "el promedio diario de las últimas 4 semanas"
    end

    rows = Ingredient.active.filter_map do |ing|
      today = usage[ing.id].to_d
      next if today.zero? && ing.min_stock.to_d.zero?
      need = today + ing.min_stock.to_d
      { ing: ing, today: today, need: need, stock: ing.stock.to_d }
    end
    return nil if rows.empty?

    short, ok = rows.partition { |r| r[:stock] < r[:need] }
    short.sort_by! { |r| [ r[:ing].supplier.to_s.downcase.presence || "~", r[:ing].name.downcase ] }
    ok.sort_by! { |r| -r[:today] }

    lines = [ ":sunrise: *Estimado de stock para hoy, #{DIAS[date.wday]} #{date.day} de #{MESES[date.month]}*",
              "_Debe haber = #{basis} + el mínimo._" ]
    if short.any?
      lines << "" << ":warning: *Reponer hoy* (#{short.size})"
      short.each { |r| lines << short_line(r) }
    else
      lines << "" << ":white_check_mark: Todo alcanza para hoy."
    end
    used = ok.select { |r| r[:today].positive? }
    if used.any?
      lines << "" << "*Alcanza* (#{ok.size})"
      used.first(MAX_OK_LINES).each do |r|
        i = r[:ing]
        lines << "- #{i.name} / hoy se usan ~#{qty(r[:today], i)} / debe haber #{qty(r[:need], i)} / hay #{qty(r[:stock], i)}"
      end
      lines << "_…y #{used.size - MAX_OK_LINES} más._" if used.size > MAX_OK_LINES
    end
    lines.join("\n")
  end

  def short_line(r)
    i = r[:ing]
    tienda = i.supplier.present? ? "se compra en #{i.supplier.strip}" : "sin tienda asignada"
    faltan = r[:need] - r[:stock]
    "- *#{i.name}* / hoy se usan ~#{qty(r[:today], i)} / debe haber #{qty(r[:need], i)} / hay #{qty(r[:stock], i)} " \
      "/ faltan #{qty(faltan, i)} / #{tienda}"
  end

  def qty(n, ing) = "#{StockAlert.fmt(n.to_d.round(1))} #{ing.unit}"

  # Sends it now. Returns nil when it worked, or the error text.
  def deliver(date: Time.zone.today)
    text = message(date: date) || "Todavía no hay insumos con consumo ni mínimo para estimar."
    SlackNotifier.post(text)
  end

  def enabled? = Setting.get("daily_report_enabled")
  def hour = Setting.get("daily_report_hour").to_i.clamp(0, 23)

  # One check of the scheduler: sends today's report if it is due.
  def tick(now: Time.zone.now)
    return unless enabled? && SlackNotifier.configured?
    return if now.hour < hour
    today = now.to_date.iso8601
    Setting.find_or_create_by!(key: SENT_KEY) { |s| s.value = "" }
    claimed = Setting.where(key: SENT_KEY).where("value IS NULL OR value <> ?", today).update_all(value: today, updated_at: Time.current)
    return unless claimed == 1

    error = deliver(date: now.to_date)
    if error
      Rails.logger.error("[reporte-diario] #{error}")
      Setting.where(key: SENT_KEY).update_all(value: "") # reintenta en el siguiente minuto
    else
      Rails.logger.info("[reporte-diario] enviado #{today}")
    end
  end

  def start_scheduler!
    return if @thread&.alive?
    @thread = Thread.new do
      Thread.current.name = "reporte-diario"
      loop do
        sleep 60
        begin
          Rails.application.executor.wrap { tick }
        rescue StandardError => e
          Rails.logger.error("[reporte-diario] #{e.class}: #{e.message}")
        end
      end
    end
  end
end
