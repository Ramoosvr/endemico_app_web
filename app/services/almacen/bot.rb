# Avisos de Procesos › Almacén en Slack (canal de Procesos; si no tiene link, #checador).
#   - Al cerrar un conteo: quién contó, cuántos insumos, merma del día y las diferencias con motivo.
#   - A las 11 PM: si no se hizo el conteo del día (o quedó a medias).
# Nunca bloquea un conteo: los errores solo se registran.
module Almacen
  module Bot
    module_function

    MISSED_KEY = "almacen_missed_sent_on".freeze
    MAX_LINES = 12

    def url = ChecadorBot.procesos_url

    def closed(count)
      return if url.blank?
      SlackNotifier.post_later(closed_text(count), url: url)
    rescue StandardError => e
      Rails.logger.error("[almacen] #{e.class}: #{e.message}")
    end

    def closed_text(count)
      who = count.barista&.name || count.user&.name || "alguien"
      diffs = count.lines.includes(:ingredient).reject(&:matches?).select(&:needs_reason?)
                   .sort_by { |l| l.value.to_d }
      head = "📦 *#{count.label}* listo · #{who} · #{count.items_total} insumos · " \
             "merma $#{format('%.0f', count.merma_value)}"
      return "#{head}\nTodo cuadró ✓" if diffs.empty?

      lines = diffs.first(MAX_LINES).map do |l|
        money = l.value.to_d.abs.positive? ? " ($#{format('%.0f', l.value.abs)})" : ""
        "• #{l.ingredient.name}: #{Counting.diff_text(l.ingredient, l.diff)}#{money} · #{l.reason.presence || 'sin motivo'}"
      end
      lines << "y #{diffs.size - MAX_LINES} más" if diffs.size > MAX_LINES
      ([ head ] + lines).join("\n")
    end

    # Lo llama el scheduler cada minuto (DailyStockReport.tick).
    def tick(now: Time.zone.now)
      return if url.blank?
      day = now.to_date
      return if now < StockCount.deadline_for(day)
      count = StockCount.for_day(day)
      return if count&.closed?

      Setting.find_or_create_by!(key: MISSED_KEY) { |s| s.value = "" }
      claimed = Setting.where(key: MISSED_KEY).where("value IS NULL OR value <> ?", day.iso8601)
                       .update_all(value: day.iso8601, updated_at: Time.current)
      return unless claimed == 1

      error = SlackNotifier.post(missed_text(day, count), url: url)
      Setting.where(key: MISSED_KEY).update_all(value: "") if error
    rescue StandardError => e
      Rails.logger.error("[almacen] #{e.class}: #{e.message}")
    end

    def missed_text(day, count)
      kind = StockCount::KINDS[StockCount.kind_for(day)].downcase
      if count
        "⚠️ El #{kind} de hoy quedó a medias: #{count.counted_count} de #{count.total} insumos y no se cerró."
      else
        "⚠️ No se hizo el #{kind} de hoy."
      end
    end
  end
end
