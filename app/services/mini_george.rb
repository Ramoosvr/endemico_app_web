# MiniGeorge: el estimado de stock por turno, basado en las métricas (como
# lo mandaba metribot antes de partirse en Edna / ROZ / Remy).
#   Debe haber = lo que se usa ese día de la semana (promedio de las últimas
#   4 semanas de ese mismo día) + el mínimo.
#   - Mañana (6:00): todo el día.
#   - Tarde (13:00): solo lo que se usa de 14:00 en adelante, contra lo que
#     queda a esa hora.
# Primero lo que falta (Comprar, con su tienda, y Preparar), luego lo que alcanza.
# Webhook propio en Ajustes → Slack; sin él, el de Edna.
# Lo manda el scheduler de cada minuto (DailyStockReport.tick); cada turno se
# reclama en la base para que salga una sola vez. Nunca bloquea una venta.
module MiniGeorge
  module_function

  URL_KEY = "minigeorge_webhook_url".freeze
  ENABLED_KEY = "minigeorge_enabled".freeze
  SHIFTS = {
    manana: { hour_key: "minigeorge_morning_hour", sent_key: "minigeorge_morning_sent_on",
              title: "Estimado de stock", icon: "📦", when: "hoy", until_hour: 13 },
    tarde:  { hour_key: "minigeorge_afternoon_hour", sent_key: "minigeorge_afternoon_sent_on",
              title: "Turno de la tarde", icon: "🌇", when: "en la tarde", until_hour: 20 }
  }.freeze
  MAX_SHORT = 20
  MAX_OK = 15

  def own_url = SlackNotifier.own_url(URL_KEY)
  def url = own_url || SlackNotifier.webhook_url
  def configured? = url.present?
  def enabled? = Setting.get(ENABLED_KEY)
  def hour(shift) = Setting.get(SHIFTS.fetch(shift)[:hour_key]).to_i.clamp(0, 23)

  # { text:, blocks: } para Slack.
  def payload(date: Time.zone.today, shift: :manana, title_prefix: nil)
    cfg = SHIFTS.fetch(shift)
    short, ok, basis = DailyStockReport.rows_for(date, shift: shift)
    day = "#{DailyStockReport::DIAS[date.wday].capitalize} #{date.day} #{DailyStockReport::MESES[date.month]}"
    cuando = cfg[:when]
    title = "#{cfg[:icon]} #{cfg[:title]} · #{day}"
    blocks = [
      { type: "header", text: { type: "plain_text", text: title, emoji: true } },
      context("*MiniGeorge* · Debe haber = #{basis} + el mínimo")
    ]
    blocks.unshift(section(title_prefix)) if title_prefix

    if short.empty? && ok.empty?
      blocks << section("Todavía no hay insumos con consumo ni mínimo para estimar.")
      return { text: [ title_prefix, title ].compact.join(" · "), blocks: blocks }
    end

    blocks << { type: "divider" }
    if short.any?
      blocks << section(":clipboard: *#{shift == :tarde ? 'Hace falta para la tarde' : 'Reponer hoy'}* · #{short.size} #{short.size == 1 ? 'insumo' : 'insumos'}")
      prep_ids = DailyStockReport.preparation_ids
      preparar, comprar = short.partition { |r| prep_ids.include?(r[:ing].id) }
      room = MAX_SHORT
      [ [ comprar, ":shopping_trolley: *Comprar*", true ], [ preparar, ":stew: *Preparar* (en Preparación)", false ] ].each do |list, head, store|
        next if list.empty?
        blocks << { type: "divider" }
        blocks << section("#{head} · #{list.size}")
        list.first(room).each do |r|
          i = r[:ing]
          tienda = store ? "   🏪 #{i.supplier.present? ? i.supplier.strip : '_sin tienda_'}" : ""
          blocks << section(
            "*#{i.name}*#{tienda}\n" \
            "Faltan *#{qty(r[:need] - r[:stock], i)}*  ·  hay #{qty(r[:stock], i)} de #{qty(r[:need], i)}  ·  #{cuando} se usan ~#{qty(r[:today], i)}"
          )
        end
        blocks << context("…y #{list.size - room} más. Velos en Métricas.") if list.size > room
        room = [ room - list.size, 5 ].max
      end
    else
      blocks << section(":white_check_mark: *Todo alcanza para #{shift == :tarde ? 'la tarde' : 'hoy'}.*")
    end

    used = ok.select { |r| r[:today].positive? }
    if used.any?
      blocks << { type: "divider" }
      lines = used.first(MAX_OK).map do |r|
        i = r[:ing]
        "✓  #{i.name}  —  hay #{qty(r[:stock], i)}  ·  #{cuando} ~#{qty(r[:today], i)}"
      end
      blocks << section(":white_check_mark: *Alcanza* · #{ok.size}\n#{lines.join("\n")}")
      blocks << context("…y #{used.size - MAX_OK} más.") if used.size > MAX_OK
    end

    falta = shift == :tarde ? "Hace falta para la tarde" : "Reponer hoy"
    alcanza = shift == :tarde ? "Todo alcanza para la tarde" : "Todo alcanza para hoy"
    preview = short.any? ? "#{falta}: #{short.first(3).map { |r| r[:ing].name }.join(', ')}#{short.size > 3 ? '…' : ''}" : alcanza
    { text: [ title_prefix, "#{title} — #{preview}" ].compact.join(" · "), blocks: blocks.first(50) }
  end

  # Lo manda ya. nil si funcionó, o el error.
  def deliver(date: Time.zone.today, shift: :manana, title_prefix: nil)
    return "Falta el link del webhook de MiniGeorge (o el de Edna)" if url.blank?
    p = payload(date: date, shift: shift, title_prefix: title_prefix)
    SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: url)
  end

  # Lo llama el scheduler cada minuto.
  def tick(now: Time.zone.now)
    return if url.blank? || !enabled?
    SHIFTS.each_key do |shift|
      DailyStockReport.safely("minigeorge #{shift}") { tick_shift(shift, now) }
    end
  end

  def tick_shift(shift, now)
    cfg = SHIFTS.fetch(shift)
    return if now.hour < hour(shift)
    # Fuera de su turno ya no sirve (p. ej. un deploy a las 4 pm no manda el de la mañana).
    return if now.hour >= [ cfg[:until_hour], hour(shift) + 1 ].max
    key = cfg[:sent_key]
    today = now.to_date.iso8601
    Setting.find_or_create_by!(key: key) { |s| s.value = "" }
    claimed = Setting.where(key: key).where("value IS NULL OR value <> ?", today).update_all(value: today, updated_at: Time.current)
    return unless claimed == 1

    error = deliver(date: now.to_date, shift: shift)
    if error
      Rails.logger.error("[minigeorge] #{shift}: #{error}")
      Setting.where(key: key).update_all(value: "") # reintenta en el siguiente minuto
    else
      Rails.logger.info("[minigeorge] estimado #{shift} enviado #{today}")
    end
  end

  def qty(n, ing) = DailyStockReport.qty(n, ing)
  def section(text) = DailyStockReport.section(text)
  def context(text) = DailyStockReport.context(text)
end
