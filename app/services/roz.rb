require "net/http"
require "openssl"

# ROZ: confirma en Slack que lo que llega a su mínimo sí se pide y llega.
#
# Para no repetir mensajes (Diego, 18 dic 2026) todo vive en UNA lista por día:
# 1. Lista del día: a la hora de Ajustes (8:00) ROZ publica la lista de
#    compras y la va editando (chat.update): lo que falta pedir con casilla,
#    tienda y cuánto pedir; lo pedido tachado con "✅ pedido por"; lo que
#    llega con "📦 llegó". Si algo llega a su mínimo antes de esa hora, la
#    lista del día sale en ese momento. Arriba dice cuánto falta, cuánto va en
#    camino y qué llegó ayer; si algo lleva desde ayer sin pedirse, etiqueta
#    al dueño (roz_owner_mention).
# 2. Al llegar al mínimo: se agrega a la lista con 🆕 y va UNA respuesta en el
#    hilo de la lista que junta lo que caiga en 10 minutos.
# 3. Si algo lleva N horas (Ajustes, 2) sin marcar, ROZ etiqueta a quien
#    compra en el hilo, máximo 2 veces al día.
# 4. Resumen a la hora de Ajustes (21:00): Edna manda un solo mensaje con lo
#    que se pidió, lo que llegó y lo que sigue faltando.
# 5. "Llegó mercancía": ROZ junta lo que llega en la misma vuelta y, 10
#    minutos después del último registro, manda la tabla
#    Insumo | Se pidió | Llegó | Cómo llegó (igual que antes).
# 7. Urgentes (columna URGENTE de la Matriz, Diego 18 dic): salen arriba con
#    🔴, el aviso de mínimo va sin esperar los 10 minutos, si en 1 hora
#    (Ajustes) no se marcan ROZ etiqueta a quien compra (aparte de los 2
#    recordatorios normales) y a las 15:00 (Ajustes) etiqueta al dueño si
#    siguen sin pedirse.
# 6. "Ya no se pide por el momento" (roz_state "paused"): Edna y ROZ no lo
#    listan aunque esté en su mínimo, sin tocar su mínimo. En cuanto se
#    registra "Llegó mercancía" de ese insumo vuelve solo.
# Sin token de bot (Ajustes → ROZ) no se puede editar ni contestar en hilo:
# todo va por webhook como mensajes sueltos.
#
# Lo pendiente se guarda en Ajustes (clave roz_state) para sobrevivir a
# reinicios. Nada de esto puede frenar una venta: errores solo al log.
module Roz
  STATE_KEY = "roz_state".freeze
  BATCH_QUIET = 10.minutes
  FORGET_AFTER = 7.days
  MESSAGE_KEEP = 3.days
  MAX_MESSAGES = 30
  # Avisos de mínimo: se juntan los que caen en este rato en una respuesta.
  ALERT_BATCH = 10.minutes
  MAX_REMINDERS_PER_DAY = 2

  module_function

  # Algo llegó a su mínimo. ids = TODA la lista de insumos en su mínimo.
  # Lo nuevo se anota y se junta en la cola de avisos; tick lo publica.
  def track_alert(ids, now: Time.current)
    update_state do |st|
      prune_not_low(st, ids)
      Ingredient.where(id: ids).find_each do |ing|
        next if st["pending"].key?(ing.id.to_s)
        st["pending"][ing.id.to_s] = { "at" => now.iso8601, "pedir" => pedir_qty(ing).to_s,
                                       "pedir_txt" => StockAlert.pedir(ing).to_s, "reminded" => false }
        st["alert_queue"]["ids"] |= [ ing.id ]
        st["alert_queue"]["first_at"] ||= now.iso8601
      end
    end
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

  # Vuelve a pedirse / prepararse (p. ej. al registrar una Preparación).
  def unpause!(id)
    return unless paused_ids.include?(id)
    update_state { |st| st["paused"].delete(id.to_s) }
  rescue StandardError => e
    Rails.logger.error("[roz] unpause #{e.class}: #{e.message}")
  end

  # Llegó mercancía: amount en la unidad del insumo. Llamar ANTES de sumar
  # al stock, para saber cuánto había que pedir.
  def record_arrival(ing, amount, now: Time.current)
    update_state do |st|
      st["batch_since"] = (now - 1.minute).iso8601 if st["arrivals"].empty?
      st["paused"].delete(ing.id.to_s) # si llegó, se volvió a pedir
      pend = st["pending"].delete(ing.id.to_s)
      if (day = today_list(st, now)) && day["ids"].include?(ing.id)
        day["arrived"] |= [ ing.id ]
      end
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
    return if SlackNotifier.roz_url.blank? && bot.nil?
    send_arrivals(now)
    send_morning(now)
    send_alerts(now)
    send_reminders(now)
    send_urgent(now)
    send_urgent_owner(now)
    send_summary(now)
  end

  def list_hour = Setting.get(:roz_list_hour).to_i.clamp(0, 23)
  def summary_hour = Setting.get(:edna_summary_hour).to_i.clamp(0, 23)
  def urgent_minutes = [ Setting.get(:roz_urgent_minutes).to_i, 15 ].max
  def urgent_owner_hour = Setting.get(:roz_urgent_owner_hour).to_i.clamp(0, 23)

  # Ids urgentes (marcados en la Matriz) de entre ids.
  def urgent_ids(ids)
    return Set.new if ids.blank?
    Ingredient.where(id: ids.map(&:to_i), urgent: true).pluck(:id).to_set
  end

  # ---- Lista del día -------------------------------------------------------

  # La lista de hoy, o nil.
  def today_list(st, now = Time.current)
    d = st["day"]
    d.present? && d["date"] == now.to_date.iso8601 ? d : nil
  end

  # Abre la lista de hoy (mensaje nuevo). La de ayer queda como estaba.
  def open_day!(st, now)
    prev = st["day"].presence || {}
    st["day"] = { "date" => now.to_date.iso8601, "ids" => st["pending"].keys.map(&:to_i),
                  "fresh" => [], "arrived" => [], "yesterday" => prev["date"] == (now.to_date - 1).iso8601 ? Array(prev["arrived"]) : [],
                  "reminders" => 0, "morning" => false }
    st["day"]
  end

  # A la hora de Ajustes: lista nueva del día (o, si ya salió antes por un
  # aviso, el resumen de la mañana en su hilo). Etiqueta al dueño si algo
  # lleva desde ayer sin pedirse.
  def send_morning(now)
    return if now.hour < list_hour
    post = nil
    update_state do |st|
      day = today_list(st, now)
      next if day && day["morning"]
      new_list = day.nil?
      day = open_day!(st, now) if new_list
      day["morning"] = true
      post = new_list ? :list : :reply
    end
    return if post.nil?
    st = read_state
    late = [ late_names(st, now), not_arrived_text(st, now) ].compact.join("\n").presence
    if post == :list
      publish_day(note: late)
    elsif late
      reply_in_day(late)
    end
  end

  # "⚠️ @Diego Desde ayer sin pedirse: X, Y" o nil.
  def late_names(st, now)
    ids = open_ids(st).select { |id| Time.zone.parse(st["pending"][id.to_s]["at"]) < now.beginning_of_day }
    return nil if ids.empty?
    names = Ingredient.where(id: ids).order(:name).pluck(:name)
    owner = Setting.get(:roz_owner_mention).to_s.strip
    ":warning: #{owner} Desde ayer sin pedirse: #{names.join(', ')}".squeeze(" ")
  end

  # Lo que se marcó como pedido y todavía no llega (Diego, 20 dic 2026): sale
  # en el resumen de la noche y en la lista de la mañana, cada día hasta que
  # se registre en "Llegó mercancía". Etiqueta a quien lo marcó.
  # "⏰ Se pidió y no ha llegado:\n• @Jorge: CIAO (desde mar 15 dic, 5 días)…" o nil.
  def not_arrived_text(st, now, title: "Se pidió y no ha llegado")
    rows = st["pending"].select { |_, v| v["pedido_por"].present? }
    return nil if rows.empty?
    ings = Ingredient.where(id: rows.keys.map(&:to_i)).index_by { |i| i.id.to_s }
    by_user = rows.select { |id, _| ings[id] }.group_by { |_, v| v["pedido_por"] }
    lines = by_user.map do |user, list|
      items = list.sort_by { |id, v| [ v["pedido_at"].to_s, ings[id].name.downcase ] }.map do |id, v|
        "#{ings[id].name} (#{since_text(v['pedido_at'], now)})"
      end
      "• <@#{user}>: #{items.join(', ')}"
    end
    ":alarm_clock: *#{title}:*\n#{lines.join("\n")}"
  end

  # "pedido hoy" / "desde ayer" / "desde mar 15 dic, 5 días".
  def since_text(at, now)
    t = at.presence && Time.zone.parse(at.to_s)
    return "pedido" if t.nil?
    days = (now.to_date - t.to_date).to_i
    case days
    when ..0 then "pedido hoy"
    when 1 then "desde ayer"
    else "desde #{fecha(t.to_date)}, #{days} días"
    end
  end

  # Avisos de mínimo juntados: se agregan a la lista con 🆕 y una sola
  # respuesta en su hilo. Si aún no hay lista hoy, sale en ese momento.
  def send_alerts(now)
    ids = nil
    new_list = false
    update_state do |st|
      q = st["alert_queue"]
      first = q["first_at"].presence && Time.zone.parse(q["first_at"])
      next if first.nil?
      ids = q["ids"].map(&:to_i).select { |id| st["pending"].key?(id.to_s) }
      # Un urgente no espera a que se junten los demás.
      if now - first < ALERT_BATCH && urgent_ids(ids).empty?
        ids = nil
        next
      end
      st["alert_queue"] = { "ids" => [] }
      next if ids.empty?
      day = today_list(st, now)
      if day.nil?
        day = open_day!(st, now)
        new_list = true
      end
      # Lo que ya está en la lista (p. ej. salió a las 8:00) no se vuelve a avisar.
      ids -= Array(day["ids"]).map(&:to_i) unless new_list
      day["ids"] |= ids
      day["fresh"] |= ids
    end
    return if ids.blank?
    names = Ingredient.where(id: ids).pluck(:name, :urgent)
                      .sort_by { |n, u| [ u ? 0 : 1, n.downcase ] }.map { |n, u| u ? "🔴 #{n}" : n }
    if new_list
      publish_day
    else
      refresh_day
      reply_in_day(":new: Llegó a su mínimo: *#{names.join(', ')}*. Ya está en la lista.")
    end
  end

  # Si algo lleva N horas sin marcar, etiqueta a quien compra en el hilo de
  # la lista. Máximo 2 veces al día.
  def send_reminders(now)
    hours = [ Setting.get(:roz_reminder_hours).to_i, 1 ].max
    due = ->(v) { !v["reminded"] && v["pedido_por"].blank? && now - Time.zone.parse(v["at"]) >= hours.hours }
    st0 = read_state
    day0 = today_list(st0, now)
    last = day0 && day0["last_reminder_at"].presence && Time.zone.parse(day0["last_reminder_at"])
    return if day0.nil? || day0["reminders"].to_i >= MAX_REMINDERS_PER_DAY || (last && now - last < hours.hours)
    return unless st0["pending"].values.any?(&due)

    low = StockAlert.list_rows.to_a.map { |r| r[:ing].id }
    open = nil
    update_state do |st|
      # Lo pedido no se olvida: sigue avisando hasta que llegue.
      st["pending"].delete_if { |_, v| v["pedido_por"].blank? && now - Time.zone.parse(v["at"]) > FORGET_AFTER }
      prune_not_low(st, low)
      day = today_list(st, now)
      next if day.nil? || day["reminders"].to_i >= MAX_REMINDERS_PER_DAY
      ask = false
      st["pending"].each_value do |v|
        next unless due.call(v)
        v["reminded"] = true
        ask = true
      end
      next unless ask
      open = open_ids(st)
      next if open.empty?
      day["reminders"] = day["reminders"].to_i + 1
      day["last_reminder_at"] = now.iso8601
      day["ids"] |= open
    end
    return if open.blank?
    names = Ingredient.where(id: open).order(:name).pluck(:name)
    mentions = Setting.get(:roz_mentions).to_s.strip
    refresh_day
    reply_in_day(":hourglass_flowing_sand: #{mentions} ¿Ya se pidió? Falta pedir: #{names.join(', ')}. Márquenlo en la lista.".squeeze(" "))
  end

  # Urgente sin marcar después de N minutos: etiqueta a quien compra en el
  # hilo, una vez por insumo (aparte de los 2 recordatorios normales).
  def send_urgent(now)
    st0 = read_state
    return if today_list(st0, now).nil?
    waiting = open_ids(st0).select do |id|
      v = st0["pending"][id.to_s]
      !v["urgent_reminded"] && now - Time.zone.parse(v["at"]) >= urgent_minutes.minutes
    end
    due = urgent_ids(waiting)
    return if due.empty?
    ids = nil
    update_state do |st|
      day = today_list(st, now)
      next if day.nil?
      ids = due.select { |id| (v = st["pending"][id.to_s]) && v["pedido_por"].blank? && !v["urgent_reminded"] }
      ids.each { |id| st["pending"][id.to_s]["urgent_reminded"] = true }
      day["ids"] |= ids
    end
    return if ids.blank?
    names = Ingredient.where(id: ids).order(:name).pluck(:name)
    mentions = Setting.get(:roz_mentions).to_s.strip
    refresh_day
    reply_in_day(":red_circle: #{mentions} *Urgente* y sigue sin pedirse: #{names.join(', ')}. ¿Ya se pidió? Márquenlo en la lista.".squeeze(" "))
  end

  # A la hora de Ajustes (15:00): si algo urgente sigue sin pedirse, etiqueta
  # al dueño. Una vez al día.
  def send_urgent_owner(now)
    return if now.hour < urgent_owner_hour
    ids = nil
    update_state do |st|
      day = today_list(st, now)
      next if day.nil? || day["urgent_owner"]
      day["urgent_owner"] = true
      ids = urgent_ids(open_ids(st)).to_a
    end
    return if ids.blank?
    names = Ingredient.where(id: ids).order(:name).pluck(:name)
    owner = Setting.get(:roz_owner_mention).to_s.strip
    reply_in_day(":rotating_light: #{owner} Urgente y todavía sin pedir: #{names.join(', ')}.".squeeze(" "))
  end

  # Resumen de la noche (Edna): qué se pidió, qué llegó y qué sigue faltando.
  def send_summary(now)
    return if now.hour < summary_hour
    st = nil
    update_state do |s|
      next if s["summary_on"] == now.to_date.iso8601
      s["summary_on"] = now.to_date.iso8601
      st = s.deep_dup
    end
    return if st.nil?
    text = summary_text(st, now)
    url = SlackNotifier.webhook_url || SlackNotifier.roz_url
    error = SlackNotifier.post(text, url: url) if url
    Rails.logger.error("[roz] resumen: #{error}") if error
  end

  def summary_text(st, now)
    day = today_list(st, now) || {}
    pedidos = Array(day["ordered"]).map(&:to_i)
    names = ->(ids) { ids.empty? ? "nada" : Ingredient.where(id: ids).order(:name).pluck(:name).join(", ") }
    open = open_ids(st)
    camino = ordered_ids_in(st)
    lines = [ ":crescent_moon: *Resumen del día* · #{fecha(now.to_date)}" ]
    lines << "✅ *Se pidió hoy:* #{names.call(pedidos)}"
    lines << "📦 *Llegó hoy:* #{names.call(Array(day['arrived']).map(&:to_i))}"
    lines << (camino.empty? ? "🚚 *Todo lo pedido ya llegó.*" : not_arrived_text(st, now))
    lines << (open.empty? ? "🎉 *No falta nada por pedir.*" : "🛒 *Sigue faltando pedir:* #{names.call(open)}")
    lines.join("\n")
  end

  DIAS = %w[dom lun mar mié jue vie sáb].freeze
  MESES = %w[ene feb mar abr may jun jul ago sep oct nov dic].freeze
  # "vie 18 dic"
  def fecha(date) = "#{DIAS[date.wday]} #{date.day} #{MESES[date.month - 1]}"

  def ordered_ids_in(st)
    st["pending"].select { |_, v| v["pedido_por"].present? }.keys.map(&:to_i).to_set
  end

  # Mensaje de la lista: resumen arriba + casillas.
  def day_blocks(st, note: nil)
    day = st["day"]
    ids = Array(day["ids"]).map(&:to_i)
    open = ids.select { |id| (v = st["pending"][id.to_s]) && v["pedido_por"].blank? }
    camino = ids.select { |id| (v = st["pending"][id.to_s]) && v["pedido_por"].present? }
    date = Date.parse(day["date"])
    urg = urgent_ids(open).size
    head = ":shopping_trolley: *Lista de compras* · #{fecha(date)}\n" \
           "Falta pedir *#{open.size}*#{" (🔴 #{urg} #{urg == 1 ? 'urgente' : 'urgentes'})" if urg.positive?} · En camino *#{camino.size}*"
    ayer = Array(day["yesterday"]).map(&:to_i)
    head += "\n📦 Llegó ayer: #{Ingredient.where(id: ayer).order(:name).pluck(:name).join(', ')}" if ayer.any?
    head += "\n#{note}" if note
    head += "\n🎉 Ya no falta nada por pedir." if open.empty? && ids.any?
    blocks = [ StockAlert.section(head) ]
    blocks += day_checklist(ids, st, fresh: Array(day["fresh"]).map(&:to_i).to_set)
    blocks << { type: "context", elements: [ { type: "mrkdwn", text: "Marca cuando ya esté pedido · 🔴 = urgente · 🆕 = llegó hoy a su mínimo" } ] }
    blocks
  end

  # Orden: lo que falta pedir (por tienda), lo pedido y lo que ya llegó.
  def day_checklist(ids, st, fresh:)
    ings = Ingredient.where(id: ids).index_by(&:id)
    ids = ids.select { |id| ings[id] }
    rank = ->(id) { (v = st["pending"][id.to_s]).nil? ? 2 : (v["pedido_por"].present? ? 1 : 0) }
    ids = ids.sort_by do |id|
      r = rank.call(id)
      [ r, r.zero? && ings[id].urgent ? 0 : 1, StockAlert.tienda(ings[id]) ? 0 : 1, StockAlert.tienda(ings[id]).to_s.downcase, ings[id].name.downcase ]
    end
    ids.each_slice(10).map do |chunk|
      options = chunk.map { |id| option_for(ings[id], st["pending"][id.to_s], fresh: fresh.include?(id)) }
      checked = options.each_with_index.select { |_, i| (v = st["pending"][chunk[i].to_s]).nil? || v["pedido_por"].present? }.map(&:first)
      box = { type: "checkboxes", action_id: "roz_pedido", options: options }
      box[:initial_options] = checked if checked.any?
      { type: "actions", block_id: "roz:#{chunk.join(',')}", elements: [ box ] }
    end
  end

  def day_text(st)
    "Lista de compras · falta pedir #{open_ids(st).size}"
  end

  # Publica la lista de hoy (mensaje nuevo) y guarda su ts para editarla.
  def publish_day(note: nil)
    st = read_state
    return if st["day"].blank?
    blocks = day_blocks(st, note: note)
    token, channel = bot(st)
    if token && channel
      res = SlackNotifier.api("chat.postMessage", { channel: channel, text: day_text(st), blocks: blocks }, token: token)
      if res["ok"]
        update_state do |s|
          next unless s["day"] && s["day"]["date"] == st["day"]["date"]
          s["day"]["ch"] = res["channel"]
          s["day"]["ts"] = res["ts"]
          s["day"]["note"] = note
        end
        return
      end
      Rails.logger.error("[roz] lista del día: #{res['error']}")
    end
    error = SlackNotifier.post_with_fallback(day_text(st), blocks: blocks, url: SlackNotifier.roz_url)
    Rails.logger.error("[roz] lista del día (webhook): #{error}") if error
  end

  # Vuelve a pintar la lista de hoy (si se publicó con token).
  def refresh_day
    st = read_state
    day = st["day"]
    token, = bot(st)
    return if token.nil? || day.blank? || day["ts"].blank?
    res = SlackNotifier.api("chat.update", { channel: day["ch"], ts: day["ts"], text: day_text(st),
                                            blocks: day_blocks(st, note: day["note"]) }, token: token)
    Rails.logger.error("[roz] chat.update lista: #{res['error']}") unless res["ok"]
  rescue StandardError => e
    Rails.logger.error("[roz] refresh_day #{e.class}: #{e.message}")
  end

  # Respuesta en el hilo de la lista de hoy (sin token: mensaje suelto).
  def reply_in_day(text)
    st = read_state
    day = st["day"]
    token, channel = bot(st)
    if token && day.present? && day["ts"].present?
      res = SlackNotifier.api("chat.postMessage", { channel: day["ch"] || channel, thread_ts: day["ts"], text: text }, token: token)
      return if res["ok"]
      Rails.logger.error("[roz] hilo: #{res['error']}")
    end
    url = SlackNotifier.roz_url
    error = SlackNotifier.post(text, url: url) if url
    Rails.logger.error("[roz] hilo (webhook): #{error}") if error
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
    # En la lista del día (y las de antes), lo que llegó dice "📦 Ya llegó".
    refresh_day
    sync_messages(rows.map { |r| r["id"] })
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
      if v.nil? then "📦 Llegó"
      elsif v["pedido_por"].present? then "✅ Pedido por <@#{v['pedido_por']}>"
      else "#{tienda}#{pedir ? " · pedir #{pedir}" : ''}"
      end
    name = v.nil? || v["pedido_por"].present? ? "~#{ing.name}~" : "#{'🔴 ' if ing.urgent}*#{ing.name}*#{' 🆕' if fresh}"
    { text: { type: "mrkdwn", text: name }, description: { type: "mrkdwn", text: desc }, value: ing.id.to_s }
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
    done = false
    new_blocks = nil
    changed = []
    update_state do |st|
      st["channel"] = channel if channel.present?
      acts.each do |a|
        ids = a["block_id"].delete_prefix("roz:").split(",").map(&:to_i)
        selected = Array(a["selected_options"]).map { |o| o["value"].to_i }
        ids.each do |id|
          v = st["pending"][id.to_s] or next
          if selected.include?(id) && v["pedido_por"].blank?
            v["pedido_por"] = user
            v["pedido_at"] = now.iso8601
            (st["day"]["ordered"] ||= []) << id if today_list(st, now) && !Array(st["day"]["ordered"]).include?(id)
            changed << id
          elsif !selected.include?(id) && v["pedido_por"].present?
            v.delete("pedido_por")
            v.delete("pedido_at")
            st["day"]["ordered"]&.delete(id) if today_list(st, now)
            changed << id
          end
        end
      end
      done = all_done?(msg_ids, st)
      stored = st["messages"].find { |m| m["ts"] == ts }
      fresh = stored ? Array(stored["fresh"]) : []
      is_day = st["day"].present? && st["day"]["ts"] == ts
      new_blocks = is_day ? day_blocks(st, note: st["day"]["note"]) : msg_blocks.reject { |b| b["block_id"] == "roz_footer" }.map do |b|
        b["block_id"].to_s.start_with?("roz:") ? checklist_blocks(b["block_id"].delete_prefix("roz:").split(",").map(&:to_i), st, fresh: fresh).first : b
      end
      new_blocks << { type: "context", block_id: "roz_footer", elements: [ { type: "mrkdwn", text: DONE_TEXT } ] } if done && !is_day
      # Un mensaje de antes (mandado por webhook) también se guarda para
      # poder marcarlo cuando marquen en otro.
      if stored.nil? && !is_day && msg_ids.any?
        title = msg_blocks.find { |b| b["type"] == "section" }&.dig("text", "text").to_s
        remember(st, channel, ts, { "title" => title, "ids" => msg_ids, "fresh" => [] }, now: now) if title.present?
      end
    end

    url = payload["response_url"].to_s
    return unless url.start_with?("https://hooks.slack.com/")
    respond(url, { replace_original: true, text: payload.dig("message", "text").to_s, blocks: new_blocks.compact })
  ensure
    # La marca también en la lista del día y en los demás mensajes de ROZ.
    if changed.present?
      refresh_day unless ts.present? && read_state.dig("day", "ts") == ts
      sync_messages(changed, skip_ts: ts)
    end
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
    st["alert_queue"] ||= { "ids" => [] }
    st["alert_queue"]["ids"] ||= []
    st["day"] ||= {}
    st
  end

  # Sin candado, solo para leer.
  def read_state
    raw = Setting.find_by(key: STATE_KEY)&.value
    normalize((JSON.parse(raw.presence || "{}") rescue {}))
  end
end
