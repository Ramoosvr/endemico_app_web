require "net/http"
require "openssl"

# ROZ: confirma en Slack que lo que Edna pidió sí se compró.
#
# 1. Cuando Edna avisa que un insumo llegó a su mínimo, ROZ lo anota con lo
#    que había que pedir y manda la lista "Por pedir" con una casilla por
#    insumo que se marca en Slack (Interactivity → /api/v1/slack/interactions).
# 2. Si a las N horas (Ajustes, 2 por defecto) quedan casillas sin marcar,
#    ROZ pregunta "¿Ya se pidió?" y etiqueta a quien compra. Al quedar todo
#    marcado contesta "¡Gracias! Quedo en espera de que lleguen."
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
    fresh = []
    blocks = nil
    update_state do |st|
      Ingredient.where(id: ids).find_each do |ing|
        next if st["pending"].key?(ing.id.to_s)
        st["pending"][ing.id.to_s] = { "at" => now.iso8601, "pedir" => pedir_qty(ing).to_s,
                                       "pedir_txt" => StockAlert.pedir(ing).to_s, "reminded" => false }
        fresh << ing.id
      end
      blocks = checklist_blocks(fresh, st) if fresh.any?
    end
    return if fresh.empty?
    title = ":clipboard: *Por pedir* (#{fresh.size}) · márcalos cuando ya estén pedidos"
    SlackNotifier.post_later(checklist_text(title, fresh), blocks: [ StockAlert.section(title) ] + blocks, url: SlackNotifier.roz_url)
  rescue StandardError => e
    Rails.logger.error("[roz] track_alert #{e.class}: #{e.message}")
  end

  # Llegó mercancía: amount en la unidad del insumo. Llamar ANTES de sumar
  # al stock, para saber cuánto había que pedir.
  def record_arrival(ing, amount, now: Time.current)
    update_state do |st|
      st["batch_since"] = (now - 1.minute).iso8601 if st["arrivals"].empty?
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
      since = st["batch_since"].presence && Time.zone.parse(st["batch_since"])
      st["arrivals"] = []
      st["last_arrival_at"] = nil
      st["batch_since"] = nil
    end
    return if rows.nil?
    since ||= now - 1.day
    p = arrivals_payload(rows, since: since)
    error = SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: SlackNotifier.roz_url) if p
    Rails.logger.error("[roz] llegadas: #{error}") if error
    # Conectado con Paco: si algo llegó sin pago, Paco avisa que hay que pagarlo.
    PacoBot.arrivals_unpaid(rows.map { |r| r["id"] }, since: since)
  end

  def send_reminders(now)
    due = []
    blocks = nil
    hours = [ Setting.get(:roz_reminder_hours).to_i, 1 ].max
    update_state do |st|
      st["pending"].delete_if { |_, v| now - Time.zone.parse(v["at"]) > FORGET_AFTER }
      st["pending"].each do |id, v|
        next if v["reminded"] || now - Time.zone.parse(v["at"]) < hours.hours
        v["reminded"] = true
        due << id.to_i if v["pedido_por"].blank?
      end
      blocks = checklist_blocks(due, st) if due.any?
    end
    return if due.empty?
    mentions = Setting.get(:roz_mentions).to_s.strip
    title = ":hourglass_flowing_sand: *¿Ya se pidió?* #{mentions}".strip
    sub = "Edna avisó hace #{hours} #{hours == 1 ? 'hora' : 'horas'}. Marca lo que ya se pidió:"
    error = SlackNotifier.post_with_fallback(checklist_text("#{title}\n#{sub}", due),
                                             blocks: [ StockAlert.section("#{title}\n#{sub}") ] + blocks, url: SlackNotifier.roz_url)
    Rails.logger.error("[roz] recordatorio: #{error}") if error
  end

  # Casillas (de 10 en 10, el máximo de Slack). El block_id lleva los ids
  # para saber qué insumos trae cada grupo cuando alguien marca.
  def checklist_blocks(ids, st)
    ings = Ingredient.where(id: ids).index_by(&:id)
    ids = ids.select { |id| ings[id] }
    ids.sort_by! { |id| [ StockAlert.tienda(ings[id]) ? 0 : 1, StockAlert.tienda(ings[id]).to_s.downcase, ings[id].name.downcase ] }
    ids.each_slice(10).map do |chunk|
      options = chunk.map { |id| option_for(ings[id], st["pending"][id.to_s]) }
      checked = options.each_with_index.select { |_, i| (v = st["pending"][chunk[i].to_s]).nil? || v["pedido_por"].present? }.map(&:first)
      box = { type: "checkboxes", action_id: "roz_pedido", options: options }
      box[:initial_options] = checked if checked.any?
      { type: "actions", block_id: "roz:#{chunk.join(',')}", elements: [ box ] }
    end
  end

  # v: lo pendiente del insumo, o nil si ya llegó.
  def option_for(ing, v)
    tienda = StockAlert.tienda(ing) || "sin tienda"
    pedir = v && v["pedir_txt"].presence
    desc =
      if v.nil? then "📦 Ya llegó"
      elsif v["pedido_por"].present? then "✅ Pedido por <@#{v['pedido_por']}>"
      else "#{tienda}#{pedir ? " · pedir #{pedir}" : ''}"
      end
    { text: { type: "mrkdwn", text: "*#{ing.name}*" }, description: { type: "mrkdwn", text: desc }, value: ing.id.to_s }
  end

  def checklist_text(title, ids)
    names = Ingredient.where(id: ids).pluck(:name)
    ([ title ] + names.map { |n| "☐ #{n}" }).join("\n")
  end

  # Alguien marcó o desmarcó casillas en Slack (payload de block_actions).
  def handle_interaction(payload, now: Time.current)
    user = payload.dig("user", "id").to_s
    acts = Array(payload["actions"]).select { |a| a["action_id"] == "roz_pedido" && a["block_id"].to_s.start_with?("roz:") }
    return if acts.empty?

    msg_blocks = Array(payload.dig("message", "blocks"))
    msg_ids = msg_blocks.filter_map { |b| b["block_id"].to_s.delete_prefix("roz:").split(",").map(&:to_i) if b["block_id"].to_s.start_with?("roz:") }.flatten
    was_done = done = false
    new_blocks = nil
    update_state do |st|
      was_done = all_done?(msg_ids, st)
      acts.each do |a|
        ids = a["block_id"].delete_prefix("roz:").split(",").map(&:to_i)
        selected = Array(a["selected_options"]).map { |o| o["value"].to_i }
        ids.each do |id|
          v = st["pending"][id.to_s] or next
          if selected.include?(id) && v["pedido_por"].blank?
            v["pedido_por"] = user
            v["pedido_at"] = now.iso8601
          elsif !selected.include?(id) && v["pedido_por"].present?
            v.delete("pedido_por")
            v.delete("pedido_at")
          end
        end
      end
      done = all_done?(msg_ids, st)
      new_blocks = msg_blocks.reject { |b| b["block_id"] == "roz_footer" }.map do |b|
        b["block_id"].to_s.start_with?("roz:") ? checklist_blocks(b["block_id"].delete_prefix("roz:").split(",").map(&:to_i), st).first : b
      end
      new_blocks << { type: "context", block_id: "roz_footer", elements: [ { type: "mrkdwn", text: "✅ Todo pedido. Quedo en espera de que lleguen." } ] } if done
    end

    url = payload["response_url"].to_s
    return unless url.start_with?("https://hooks.slack.com/")
    respond(url, { replace_original: true, text: payload.dig("message", "text").to_s, blocks: new_blocks.compact })
    respond(url, { replace_original: false, response_type: "in_channel", text: "¡Gracias <@#{user}>! Quedo en espera de que lleguen. 📦" }) if done && !was_done
  end

  def all_done?(ids, st)
    ids.any? && ids.all? { |id| (v = st["pending"][id.to_s]).nil? || v["pedido_por"].present? }
  end

  def respond(url, body)
    uri = URI(url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 5
    res = http.post(uri.request_uri, body.to_json, "Content-Type" => "application/json")
    Rails.logger.error("[roz] response_url #{res.code}: #{res.body.to_s.truncate(120)}") unless res.is_a?(Net::HTTPSuccess)
  end

  # Slack firma cada petición: v0=HMAC_SHA256(secret, "v0:<timestamp>:<body>").
  def valid_signature?(body:, timestamp:, signature:)
    secret = Setting.get(:roz_signing_secret).to_s.strip.presence || Setting.get(:slack_signing_secret).to_s.strip.presence
    return false if secret.nil? || timestamp.blank? || signature.blank?
    return false if (Time.now.to_i - timestamp.to_i).abs > 5.minutes.to_i
    expected = "v0=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "v0:#{timestamp}:#{body}")
    ActiveSupport::SecurityUtils.secure_compare(expected, signature)
  end

  # rows: [{ "id", "pedido", "llego" }]. { text:, blocks: } o nil.
  # since: desde cuándo buscar las entradas de esta vuelta, para decir por
  # proveedor si ya se pagó (Paco). nil = sin esas líneas.
  def arrivals_payload(rows, intro: nil, since: nil)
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
    pagos = since ? PacoBot.roz_lines(rows.map { |r| r["id"] }, since: since) : []
    if pagos.any?
      blocks << StockAlert.section(([ "*Pagos*" ] + pagos).join("\n"))
      lines += [ "Pagos:" ] + pagos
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
