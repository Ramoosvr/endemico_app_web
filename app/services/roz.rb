# ROZ: confirma en Slack que lo que Edna pidió sí se compró.
#
# 1. Cuando Edna avisa que un insumo llegó a su mínimo, ROZ lo anota con lo
#    que había que pedir en ese momento.
# 2. Si a las N horas (Ajustes, 2 por defecto) no se ha registrado "Llegó
#    mercancía" de esos insumos, ROZ avisa "Todavía no se han comprado" y
#    etiqueta a quien compra.
# 3. Cuando se registra "Llegó mercancía", ROZ junta lo que llega en la misma
#    vuelta y, 10 minutos después del último registro, manda una tabla:
#    Insumo | Se pidió | Llegó | Cómo llegó.
#
# Lo pendiente se guarda en Ajustes (clave roz_state) para sobrevivir a
# reinicios. Nada de esto puede frenar una venta: errores solo al log.
module Roz
  STATE_KEY = "roz_state".freeze
  BATCH_QUIET = 10.minutes
  FORGET_AFTER = 7.days

  module_function

  # Edna acaba de avisar de estos insumos.
  def track_alert(ids, now: Time.current)
    update_state do |st|
      Ingredient.where(id: ids).find_each do |ing|
        next if st["pending"].key?(ing.id.to_s)
        st["pending"][ing.id.to_s] = { "at" => now.iso8601, "pedir" => pedir_qty(ing).to_s, "reminded" => false }
      end
    end
  rescue StandardError => e
    Rails.logger.error("[roz] track_alert #{e.class}: #{e.message}")
  end

  # Llegó mercancía: amount en la unidad del insumo. Llamar ANTES de sumar
  # al stock, para saber cuánto había que pedir.
  def record_arrival(ing, amount, now: Time.current)
    update_state do |st|
      pend = st["pending"].delete(ing.id.to_s)
      pedido = pend ? pend["pedir"] : (ing.stock.to_d <= ing.min_stock.to_d ? pedir_qty(ing).to_s : "")
      row = st["arrivals"].find { |a| a["id"] == ing.id }
      if row
        row["llego"] = (row["llego"].to_d + amount.to_d).to_s
      else
        st["arrivals"] << { "id" => ing.id, "pedido" => pedido, "llego" => amount.to_d.to_s }
      end
      st["last_arrival_at"] = now.iso8601
    end
  rescue StandardError => e
    Rails.logger.error("[roz] record_arrival #{e.class}: #{e.message}")
  end

  # Una vuelta del programador (cada minuto).
  def tick(now: Time.current)
    return if SlackNotifier.roz_url.blank?
    send_arrivals(now)
    send_reminders(now)
  end

  def send_arrivals(now)
    rows = nil
    update_state do |st|
      last = st["last_arrival_at"].presence && Time.zone.parse(st["last_arrival_at"])
      next if st["arrivals"].empty? || last.nil? || now - last < BATCH_QUIET
      rows = st["arrivals"]
      st["arrivals"] = []
      st["last_arrival_at"] = nil
    end
    return if rows.nil?
    p = arrivals_payload(rows)
    error = SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: SlackNotifier.roz_url) if p
    Rails.logger.error("[roz] llegadas: #{error}") if error
  end

  def send_reminders(now)
    due = []
    hours = [ Setting.get(:roz_reminder_hours).to_i, 1 ].max
    update_state do |st|
      st["pending"].delete_if { |_, v| now - Time.zone.parse(v["at"]) > FORGET_AFTER }
      st["pending"].each do |id, v|
        next if v["reminded"] || now - Time.zone.parse(v["at"]) < hours.hours
        v["reminded"] = true
        due << [ id.to_i, v ]
      end
    end
    return if due.empty?
    p = reminder_payload(due, hours: hours)
    error = SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: SlackNotifier.roz_url) if p
    Rails.logger.error("[roz] recordatorio: #{error}") if error
  end

  # rows: [{ "id", "pedido", "llego" }]. { text:, blocks: } o nil.
  def arrivals_payload(rows, intro: nil)
    ings = Ingredient.where(id: rows.map { |r| r["id"] }).index_by(&:id)
    rows = rows.filter_map { |r| (ing = ings[r["id"]]) && r.merge("ing" => ing) }
    return nil if rows.empty?
    rows.sort_by! { |r| [ StockAlert.tienda(r["ing"]) ? 0 : 1, StockAlert.tienda(r["ing"]).to_s.downcase, r["ing"].name.downcase ] }

    title = ":package: *Llegó mercancía* (#{rows.size})"
    header = [ "Insumo", "Se pidió", "Llegó", "Cómo llegó" ].map { |h| StockAlert.bold_cell(h) }
    table = [ header ] + rows.map do |r|
      ing = r["ing"]
      pedido = r["pedido"].presence&.to_d
      [ StockAlert.name_cell(ing.name), StockAlert.text_cell(pedido ? DailyStockReport.qty(pedido, ing) : "—"),
        StockAlert.text_cell(DailyStockReport.qty(r["llego"].to_d, ing)), StockAlert.text_cell(status(ing, pedido, r["llego"].to_d)) ]
    end
    blocks = []
    blocks << StockAlert.section(intro) if intro
    blocks << StockAlert.section(title)
    blocks << { type: "table", column_settings: [ { is_wrapped: true }, { align: "right" }, { align: "right" }, { is_wrapped: true } ],
                rows: table }
    blocks << { type: "context", elements: [ { type: "mrkdwn", text: "Se pidió = lo que Edna dijo que había que pedir" } ] }
    lines = rows.map do |r|
      pedido = r["pedido"].presence&.to_d
      "- #{r['ing'].name}: llegó #{DailyStockReport.qty(r['llego'].to_d, r['ing'])} · #{status(r['ing'], pedido, r['llego'].to_d)}"
    end
    { text: ([ intro, title ].compact + lines).join("\n"), blocks: blocks }
  end

  # "✅ completo", "⚠️ faltaron 2 pza", "➕ 3 pza de más", "no estaba en la lista".
  def status(ing, pedido, llego)
    return "no estaba en la lista" if pedido.nil? || pedido.zero?
    diff = llego - pedido
    return "✅ completo" if diff.abs <= pedido * 0.02
    diff.negative? ? "⚠️ faltaron #{DailyStockReport.qty(-diff, ing)}" : "➕ #{DailyStockReport.qty(diff, ing)} de más"
  end

  # due: [[id, { "at", "pedir" }]]
  def reminder_payload(due, hours:)
    ings = Ingredient.where(id: due.map(&:first)).index_by(&:id)
    rows = due.filter_map { |id, v| (ing = ings[id]) && [ ing, v ] }
    return nil if rows.empty?
    rows.sort_by! { |ing, _| [ StockAlert.tienda(ing) ? 0 : 1, StockAlert.tienda(ing).to_s.downcase, ing.name.downcase ] }

    mentions = Setting.get(:roz_mentions).to_s.strip
    title = ":hourglass_flowing_sand: *Todavía no se han comprado* (#{rows.size}) #{mentions}".strip
    sub = "Edna avisó hace #{hours} #{hours == 1 ? 'hora' : 'horas'} y no se ha registrado en *Llegó mercancía*."
    header = %w[Insumo Tienda Hay Pedir].map { |h| StockAlert.bold_cell(h) }
    table = [ header ] + rows.map do |ing, v|
      pedir = v["pedir"].presence&.to_d
      [ StockAlert.name_cell(ing.name), StockAlert.text_cell(StockAlert.tienda(ing) || "Sin tienda"),
        StockAlert.text_cell(DailyStockReport.qty(ing.stock, ing)), StockAlert.text_cell(pedir ? DailyStockReport.qty(pedir, ing) : "—") ]
    end
    blocks = [ StockAlert.section("#{title}\n#{sub}"),
               { type: "table", column_settings: [ { is_wrapped: true }, { is_wrapped: true }, { align: "right" }, { align: "right" } ], rows: table } ]
    lines = rows.map { |ing, _| "- #{ing.name} (#{StockAlert.tienda(ing) || 'sin tienda'})" }
    { text: ([ title, sub ] + lines).join("\n"), blocks: blocks }
  end

  # Cuánto había que pedir (en la unidad del insumo), como en la tabla de Edna.
  def pedir_qty(ing)
    sug = Inventory::Usage.order_suggestion(ing)
    return "" if sug.nil?
    q = sug[:quantity].to_d
    ing.unit == "pza" ? q.ceil : q
  end

  def update_state
    Setting.transaction do
      rec = Setting.lock.find_or_create_by!(key: STATE_KEY) { |s| s.value = "{}" }
      st = (JSON.parse(rec.value.presence || "{}") rescue {})
      st["pending"] ||= {}
      st["arrivals"] ||= []
      yield st
      rec.update!(value: st.to_json)
    end
  end
end
