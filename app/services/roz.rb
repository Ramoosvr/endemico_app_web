require "net/http"
require "openssl"

# ROZ: confirma en Slack que lo que Edna pidió sí se compró.
#
# 1. Cuando Edna avisa que un insumo llegó a su mínimo, ROZ lo anota con lo
#    que había que pedir y manda la lista "Por pedir" con una casilla por
#    insumo que se marca en Slack (Interactivity → /api/v1/slack/interactions).
#    La lista trae SIEMPRE todo lo que falta pedir (lo nuevo con 🆕); lo que
#    ya se pidió o ya llegó no se repite. Edna también lo quita de su tabla.
# 2. Si a las N horas (Ajustes, 2 por defecto) quedan casillas sin marcar,
#    ROZ pregunta "¿Ya se pidió?" con todo lo que falta pedir y etiqueta a
#    quien compra. Al quedar todo marcado contesta "¡Gracias! Quedo en
#    espera de que lleguen."
#    Con token de bot (Ajustes → ROZ) cada mensaje se guarda (roz_state
#    "messages") y una marca se pinta en TODOS los mensajes donde sale ese
#    insumo (chat.update). Sin token, va por webhook como antes.
#    2 minutos después de la última marca, Edna vuelve a mandar lo que falta
#    pedir, o "Ya no falta nada por pedir".
# 3. Cuando se registra "Llegó mercancía", ROZ junta lo que llega en la misma
#    vuelta y, 10 minutos después del último registro, manda una tabla:
#    Insumo | Se pidió | Llegó | Cómo llegó.
#
# 5. "Ya no se pide por el momento" (roz_state "paused"): Edna y ROZ no lo
#    listan aunque esté en su mínimo, sin tocar su mínimo. En cuanto se
#    registra "Llegó mercancía" de ese insumo vuelve solo: si llegó es
#    porque se volvió a pedir.
#
# Lo pendiente se guarda en Ajustes (clave roz_state) para sobrevivir a
# reinicios. Nada de esto puede frenar una venta: errores solo al log.
module Roz
  STATE_KEY = "roz_state".freeze
  BATCH_QUIET = 10.minutes
  FORGET_AFTER = 7.days
  MESSAGE_KEEP = 3.days
  MAX_MESSAGES = 30
  # Edna vuelve a mandar lo que falta pedir este tiempo después de la última
  # marca (así no manda una lista por cada casilla).
  EDNA_REFRESH_AFTER = 2.minutes

  module_function

  # Edna acaba de avisar. ids = TODA su lista de insumos en su mínimo.
  # ROZ manda "Por pedir" con todo lo que falta pedir (lo nuevo con 🆕), solo
  # si hay algo nuevo; lo que ya se pidió o ya llegó no se repite.
  def track_alert(ids, now: Time.current)
    msg = nil
    update_state do |st|
      prune_not_low(st, ids)
      fresh = []
      Ingredient.where(id: ids).find_each do |ing|
        next if st["pending"].key?(ing.id.to_s)
        st["pending"][ing.id.to_s] = { "at" => now.iso8601, "pedir" => pedir_qty(ing).to_s,
                                       "pedir_txt" => StockAlert.pedir(ing).to_s, "reminded" => false }
        fresh << ing.id
      end
      open = open_ids(st)
      next if fresh.empty? || open.empty?
      title = ":clipboard: *Por pedir* (#{open.size}) · márcalos cuando ya estén pedidos"
      # Si todo es nuevo no hace falta marcar nada con 🆕.
      fresh = [] if fresh.size >= open.size
      title += "\n🆕 = nuevo en esta lista" if fresh.any?
      msg = { "title" => title, "ids" => open, "fresh" => fresh }
    end
    deliver_later(msg) if msg
  rescue StandardError => e
    Rails.logger.error("[roz] track_alert #{e.class}: #{e.message}")
  end

  # Lo que sigue sin pedir (ids), en el orden en que Edna lo avisó.
  def open_ids(st)
    st["pending"].select { |_, v| v["pedido_por"].blank? }.keys.map(&:to_i)
  end

  # Ids que ya alguien marcó como pedidos y aún no llegan (Edna los quita).
  def ordered_ids
    st = read_state
    st["pending"].select { |_, v| v["pedido_por"].present? }.keys.map(&:to_i).to_set
  rescue StandardError
    Set.new
  end

  # Si un insumo ya no está en su mínimo (llegó por conteo o ajuste, o le
  # pusieron mínimo 0 porque ya no se pide), sale de lo pendiente. low_ids = lo que hoy está en su mínimo.
  def prune_not_low(st, low_ids)
    st["paused"].each_key { |id| st["pending"].delete(id) }
    low = low_ids.map(&:to_s).to_set
    gone = st["pending"].keys.reject { |id| low.include?(id) }
    return if gone.empty?
    # Sigue si se acabó y tiene mínimo; mínimo 0 en la Matriz = ya no se pide.
    still_out = Ingredient.where(id: gone).where("stock <= 0 AND min_stock > 0").pluck(:id).map(&:to_s).to_set
    gone.each { |id| st["pending"].delete(id) unless still_out.include?(id) }
  end

  # Ids que por el momento ya no se piden (Edna y ROZ los saltan).
  def paused_ids
    read_state["paused"].keys.map(&:to_i).to_set
  rescue StandardError
    Set.new
  end

  # Ya no se piden por el momento: salen de lo pendiente y de las listas
  # hasta que se registre que llegaron.
  def pause!(ids, now: Time.current)
    update_state do |st|
      ids.each do |id|
        st["paused"][id.to_s] = now.iso8601
        st["pending"].delete(id.to_s)
      end
    end
  end

  # Llegó mercancía: amount en la unidad del insumo. Llamar ANTES de sumar
  # al stock, para saber cuánto había que pedir.
  def record_arrival(ing, amount, now: Time.current)
    update_state do |st|
      st["batch_since"] = (now - 1.minute).iso8601 if st["arrivals"].empty?
      st["paused"].delete(ing.id.to_s) # si llegó, se volvió a pedir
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
    send_edna_refresh(now)
  end

  # Después de que marcan algo como pedido, Edna manda otra vez su tabla con
  # lo que falta pedir; si ya no falta nada, lo dice.
  def send_edna_refresh(now)
    due = false
    update_state do |st|
      at = st["edna_refresh_at"].presence && Time.zone.parse(st["edna_refresh_at"])
      next if at.nil? || now < at
      st.delete("edna_refresh_at")
      due = true
    end
    return unless due
    url = SlackNotifier.webhook_url
    return if url.blank?
    payload = StockAlert.list_payload(intro: ":arrows_counterclockwise: *Lo que falta pedir* (ya sin lo que marcaron como pedido)")
    error =
      if payload
        SlackNotifier.post_with_fallback(payload[:text], blocks: payload[:blocks], url: url)
      else
        waiting = ordered_ids.size
        text = ":white_check_mark: *Ya no falta nada por pedir.*"
        text += " #{waiting} #{waiting == 1 ? 'cosa pedida' : 'cosas pedidas'}, en espera de que #{waiting == 1 ? 'llegue' : 'lleguen'}." if waiting.positive?
        SlackNotifier.post(text, url: url)
      end
    Rails.logger.error("[roz] edna refresh: #{error}") if error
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
    # En las listas de antes, lo que llegó ahora dice "📦 Ya llegó".
    sync_messages(rows.map { |r| r["id"] })
  end

  # A las N horas de cada aviso de Edna, si algo de ese aviso sigue sin
  # marcar, pregunta "¿Ya se pidió?" con TODO lo que falta pedir.
  def send_reminders(now)
    hours = [ Setting.get(:roz_reminder_hours).to_i, 1 ].max
    due = ->(v) { !v["reminded"] && now - Time.zone.parse(v["at"]) >= hours.hours }
    return unless read_state["pending"].values.any?(&due)

    low = StockAlert.list_rows.to_a.map { |r| r[:ing].id }
    msg = nil
    update_state do |st|
      st["pending"].delete_if { |_, v| now - Time.zone.parse(v["at"]) > FORGET_AFTER }
      prune_not_low(st, low)
      ask = false
      st["pending"].each_value do |v|
        next unless due.call(v)
        v["reminded"] = true
        ask ||= v["pedido_por"].blank?
      end
      open = open_ids(st)
      next unless ask && open.any?
      mentions = Setting.get(:roz_mentions).to_s.strip
      title = ":hourglass_flowing_sand: *¿Ya se pidió?* #{mentions}".strip +
              "\nFalta pedir #{open.size} #{open.size == 1 ? 'cosa' : 'cosas'}. Marca lo que ya se pidió:"
      msg = { "title" => title, "ids" => open, "fresh" => [] }
    end
    deliver(msg) if msg
  end

  # Casillas (de 10 en 10, el máximo de Slack). El block_id lleva los ids
  # para saber qué insumos trae cada grupo cuando alguien marca.
  def checklist_blocks(ids, st, fresh: [])
    fresh = fresh.map(&:to_i).to_set
    ings = Ingredient.where(id: ids).index_by(&:id)
    ids = ids.select { |id| ings[id] }
    ids = ids.sort_by { |id| [ StockAlert.tienda(ings[id]) ? 0 : 1, StockAlert.tienda(ings[id]).to_s.downcase, ings[id].name.downcase ] }
    ids.each_slice(10).map do |chunk|
      options = chunk.map { |id| option_for(ings[id], st["pending"][id.to_s], fresh: fresh.include?(id)) }
      checked = options.each_with_index.select { |_, i| (v = st["pending"][chunk[i].to_s]).nil? || v["pedido_por"].present? }.map(&:first)
      box = { type: "checkboxes", action_id: "roz_pedido", options: options }
      box[:initial_options] = checked if checked.any?
      { type: "actions", block_id: "roz:#{chunk.join(',')}", elements: [ box ] }
    end
  end

  # v: lo pendiente del insumo, o nil si ya llegó.
  def option_for(ing, v, fresh: false)
    tienda = StockAlert.tienda(ing) || "sin tienda"
    pedir = v && v["pedir_txt"].presence
    desc =
      if v.nil? then "📦 Ya llegó"
      elsif v["pedido_por"].present? then "✅ Pedido por <@#{v['pedido_por']}>"
      else "#{tienda}#{pedir ? " · pedir #{pedir}" : ''}"
      end
    { text: { type: "mrkdwn", text: "*#{ing.name}*#{' 🆕' if fresh}" }, description: { type: "mrkdwn", text: desc }, value: ing.id.to_s }
  end

  def checklist_text(title, ids)
    names = Ingredient.where(id: ids).pluck(:name)
    ([ title ] + names.map { |n| "☐ #{n}" }).join("\n")
  end

  DONE_TEXT = "✅ Todo pedido. Quedo en espera de que lleguen.".freeze

  # Título + casillas (+ "Todo pedido" cuando ya no falta nada).
  def message_blocks(msg, st)
    ids = msg["ids"].map(&:to_i)
    blocks = [ StockAlert.section(msg["title"]) ] + checklist_blocks(ids, st, fresh: Array(msg["fresh"]))
    blocks << { type: "context", block_id: "roz_footer", elements: [ { type: "mrkdwn", text: DONE_TEXT } ] } if all_done?(ids, st)
    blocks
  end

  def deliver_later(msg)
    return if Rails.env.test?
    Thread.new do
      Rails.application.executor.wrap { deliver(msg) }
    rescue StandardError => e
      Rails.logger.error("[roz] deliver #{e.class}: #{e.message}")
    end
  end

  # Con token de bot se manda por la API para guardar el mensaje y poder
  # marcarlo después; sin token (o si falla), por el webhook como antes.
  def deliver(msg)
    st = read_state
    blocks = message_blocks(msg, st)
    text = checklist_text(msg["title"], msg["ids"])
    token, channel = bot(st)
    if token && channel
      res = SlackNotifier.api("chat.postMessage", { channel: channel, text: text, blocks: blocks }, token: token)
      if res["ok"]
        update_state { |s| remember(s, res["channel"], res["ts"], msg) }
        return
      end
      Rails.logger.error("[roz] chat.postMessage: #{res['error']}")
    end
    error = SlackNotifier.post_with_fallback(text, blocks: blocks, url: SlackNotifier.roz_url)
    Rails.logger.error("[roz] lista: #{error}") if error
  end

  # [token, canal] o nil si ROZ no tiene token de bot.
  def bot(st = read_state)
    token = Setting.get(:roz_bot_token).to_s.strip
    return nil unless token.start_with?("xoxb-")
    channel = Setting.get(:roz_channel).to_s.strip.presence || st["channel"].presence
    channel ? [ token, channel ] : nil
  end

  # Guarda un mensaje con casillas para poder actualizarlo después.
  def remember(st, channel, ts, msg, now: Time.current)
    return if channel.blank? || ts.blank?
    st["messages"].reject! { |m| m["ts"] == ts }
    st["messages"] << msg.slice("title", "ids", "fresh").merge("ch" => channel, "ts" => ts, "at" => now.iso8601)
    st["messages"].reject! { |m| now - Time.zone.parse(m["at"]) > MESSAGE_KEEP }
    st["messages"] = st["messages"].last(MAX_MESSAGES)
  end

  # Vuelve a pintar los mensajes guardados que traen alguno de estos insumos
  # (menos skip_ts, que ya se actualizó), para que una marca se vea en todos.
  def sync_messages(ids, skip_ts: nil)
    st = read_state
    token, = bot(st)
    return if token.nil?
    ids = ids.map(&:to_i).to_set
    st["messages"].reverse_each.select { |m| m["ts"] != skip_ts && m["ids"].any? { |id| ids.include?(id.to_i) } }
                  .first(MAX_MESSAGES).each do |m|
      res = SlackNotifier.api("chat.update", { channel: m["ch"], ts: m["ts"], text: checklist_text(m["title"], m["ids"]),
                                              blocks: message_blocks(m, st) }, token: token)
      Rails.logger.error("[roz] chat.update #{m['ts']}: #{res['error']}") unless res["ok"]
    end
  rescue StandardError => e
    Rails.logger.error("[roz] sync #{e.class}: #{e.message}")
  end

  # Alguien marcó o desmarcó casillas en Slack (payload de block_actions).
  def handle_interaction(payload, now: Time.current)
    user = payload.dig("user", "id").to_s
    acts = Array(payload["actions"]).select { |a| a["action_id"] == "roz_pedido" && a["block_id"].to_s.start_with?("roz:") }
    return if acts.empty?

    msg_blocks = Array(payload.dig("message", "blocks"))
    msg_ids = msg_blocks.filter_map { |b| b["block_id"].to_s.delete_prefix("roz:").split(",").map(&:to_i) if b["block_id"].to_s.start_with?("roz:") }.flatten
    ts = payload.dig("container", "message_ts").presence || payload.dig("message", "ts")
    channel = payload.dig("container", "channel_id").presence || payload.dig("channel", "id")
    was_done = done = false
    new_blocks = nil
    changed = []
    update_state do |st|
      st["channel"] = channel if channel.present?
      was_done = all_done?(msg_ids, st)
      acts.each do |a|
        ids = a["block_id"].delete_prefix("roz:").split(",").map(&:to_i)
        selected = Array(a["selected_options"]).map { |o| o["value"].to_i }
        ids.each do |id|
          v = st["pending"][id.to_s] or next
          if selected.include?(id) && v["pedido_por"].blank?
            v["pedido_por"] = user
            v["pedido_at"] = now.iso8601
            changed << id
          elsif !selected.include?(id) && v["pedido_por"].present?
            v.delete("pedido_por")
            v.delete("pedido_at")
            changed << id
          end
        end
      end
      done = all_done?(msg_ids, st)
      st["edna_refresh_at"] = (now + EDNA_REFRESH_AFTER).iso8601 if changed.any?
      stored = st["messages"].find { |m| m["ts"] == ts }
      fresh = stored ? Array(stored["fresh"]) : []
      new_blocks = msg_blocks.reject { |b| b["block_id"] == "roz_footer" }.map do |b|
        b["block_id"].to_s.start_with?("roz:") ? checklist_blocks(b["block_id"].delete_prefix("roz:").split(",").map(&:to_i), st, fresh: fresh).first : b
      end
      new_blocks << { type: "context", block_id: "roz_footer", elements: [ { type: "mrkdwn", text: DONE_TEXT } ] } if done
      # Un mensaje de antes (mandado por webhook) también se guarda para
      # poder marcarlo cuando marquen en otro.
      if stored.nil? && msg_ids.any?
        title = msg_blocks.find { |b| b["type"] == "section" }&.dig("text", "text").to_s
        remember(st, channel, ts, { "title" => title, "ids" => msg_ids, "fresh" => [] }, now: now) if title.present?
      end
    end

    url = payload["response_url"].to_s
    return unless url.start_with?("https://hooks.slack.com/")
    respond(url, { replace_original: true, text: payload.dig("message", "text").to_s, blocks: new_blocks.compact })
    respond(url, { replace_original: false, response_type: "in_channel", text: "¡Gracias <@#{user}>! Quedo en espera de que lleguen. 📦" }) if done && !was_done
  ensure
    # La marca también en los demás mensajes de ROZ donde sale ese insumo.
    sync_messages(changed, skip_ts: ts) if changed.present?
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
      normalize(st)
      yield st
      rec.update!(value: st.to_json)
    end
  end

  def normalize(st)
    st["pending"] ||= {}
    st["arrivals"] ||= []
    st["messages"] ||= []
    st["paused"] ||= {}
    st
  end

  # Sin candado, solo para leer.
  def read_state
    raw = Setting.find_by(key: STATE_KEY)&.value
    normalize((JSON.parse(raw.presence || "{}") rescue {}))
  end
end
