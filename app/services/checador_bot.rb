# Vision: bot del canal #checador (Ajustes → Slack → Vision):
#   - cada entrada y salida de las baristas (Face ID), con turno, hora y si llegó tarde;
#   - cada checklist de Procesos cafetería en cuanto se completa (abrir/cerrar mañana y tarde);
#   - a la hora límite (entrada del turno + minutos de Ajustes) revisa abrir mañana y abrir tarde
#     y avisa qué tareas faltan.
# Solo manda si tiene su propio webhook: nunca cae al canal de Edna.
# Nunca bloquea una checada ni un checklist: se manda en segundo plano y los errores solo se registran.
module ChecadorBot
  URL_KEY = "checador_webhook_url".freeze
  # Checklists ya avisados hoy, para no repetir si alguien desmarca y vuelve a marcar.
  STATE_KEY = "checador_state".freeze

  module_function

  # Lo de procesos (checklist completo y revisión de abrir) va a #procesos si tiene su link;
  # si no, a #checador como siempre.
  PROCESOS_URL_KEY = "procesos_webhook_url".freeze

  def url = SlackNotifier.own_url(URL_KEY)
  def configured? = url.present?
  def procesos_own_url = SlackNotifier.own_url(PROCESOS_URL_KEY)
  def procesos_url = procesos_own_url || url

  # Después de una checada (Attendance::Punch::Result).
  def punch(result)
    return unless configured?
    SlackNotifier.post_later(punch_text(result), url: url)
  rescue StandardError => e
    Rails.logger.error("[checador] #{e.class}: #{e.message}")
  end

  def punch_text(result)
    p = result.punch
    name = "*#{p.barista.name}*"
    turno = ProcessTask.shift_name(p.shift, p.day)
    hora = clock(p.punched_at)
    if p.kind == "entrada"
      icon, label = punctuality(p.shift, p.punched_at)
      extra = [ label ]
      extra << "responsable del turno" if result.lead_assigned
      "#{icon} #{name} entró · #{turno} · #{hora}#{extra.any? ? " · #{extra.join(' · ')}" : ''}"
    else
      entrada = AttendancePunch.where(barista_id: p.barista_id, day: p.day, kind: "entrada")
                               .where(punched_at: ...p.punched_at).order(:punched_at).last
      worked = entrada ? " · trabajó #{duration(((p.punched_at - entrada.punched_at) / 60).floor)}" : ""
      "👋 #{name} salió · #{turno} · #{hora}#{worked}"
    end
  end

  # Después de marcar una tarea: si con eso el checklist quedó completo, avisa una vez al día.
  def checklist_progress(checklist, day: Date.current, at: Time.current)
    return if procesos_url.blank?
    state = Processes::DayChecklist.new(checklist, day)
    return unless state.complete?
    return unless mark_sent(checklist, day)

    SlackNotifier.post_later(checklist_text(state, at), url: procesos_url)
  rescue StandardError => e
    Rails.logger.error("[checador] #{e.class}: #{e.message}")
  end

  def checklist_text(state, at)
    lead = ShiftLead.includes(:barista).find_by(day: state.day, shift: state.shift)&.barista&.name
    notes = state.checks.values.count { |c| c.note.present? }
    parts = [ "✅ *#{state.label}* completo · #{clock(at)}", "#{state.total} de #{state.total} tareas" ]
    parts << "responsable: #{lead}" if lead
    parts << "📝 #{notes} #{notes == 1 ? 'observación' : 'observaciones'}" if notes.positive?
    parts.join(" · ")
  end

  # true solo la primera vez que se avisa ese checklist ese día.
  def mark_sent(checklist, day, key: STATE_KEY)
    Setting.transaction do
      rec = Setting.lock.find_or_create_by!(key: key) { |s| s.value = "{}" }
      st = (JSON.parse(rec.value.presence || "{}") rescue {})
      sent = st.is_a?(Hash) ? Array(st[day.iso8601]) : []
      next false if sent.include?(checklist)

      rec.update!(value: { day.iso8601 => sent + [ checklist ] }.to_json)
      true
    end
  end

  def unmark_sent(checklist, day, key:)
    Setting.transaction do
      rec = Setting.lock.find_by(key: key)
      next unless rec
      st = (JSON.parse(rec.value.presence || "{}") rescue {})
      sent = st.is_a?(Hash) ? Array(st[day.iso8601]) - [ checklist ] : []
      rec.update!(value: { day.iso8601 => sent }.to_json)
    end
  end

  # Resumen de llegadas a la hora de Ajustes (6:30 y 13:30): quién checó, a tiempo o tarde,
  # y cómo va el checklist de abrir de ese turno.
  REPORTS = {
    "manana" => { time_key: "vision_morning_report", sent_key: "vision_manana_sent_on", abrir: "abrir_manana" },
    "tarde"  => { time_key: "vision_afternoon_report", sent_key: "vision_tarde_sent_on", abrir: "abrir_tarde" }
  }.freeze
  SUNDAY_REPORT_KEY = "vision_sunday_report".freeze
  # Si el POS estuvo apagado a la hora, aún manda dentro de esta ventana; después ya no.
  REPORT_WINDOW = 3.hours

  # El domingo hay un solo turno: un solo resumen (Ajustes, 10:30) y nada en la tarde.
  def report_time(shift, day)
    key = REPORTS.fetch(shift)[:time_key]
    if day.sunday?
      return nil if shift == "tarde"
      key = SUNDAY_REPORT_KEY
    end
    h, m = Setting.get(key).to_s.split(":").map(&:to_i)
    return nil if h.nil?
    Time.zone.local(day.year, day.month, day.day, h, m.to_i)
  end

  # Lo llama el scheduler cada minuto (DailyStockReport.tick).
  def tick(now: Time.zone.now)
    tick_abrir(now) if procesos_url.present?
    return unless configured?
    REPORTS.each do |shift, cfg|
      at = report_time(shift, now.to_date)
      next if at.nil? || now < at || now >= at + REPORT_WINDOW

      today = now.to_date.iso8601
      Setting.find_or_create_by!(key: cfg[:sent_key]) { |r| r.value = "" }
      claimed = Setting.where(key: cfg[:sent_key]).where("value IS NULL OR value <> ?", today)
                       .update_all(value: today, updated_at: Time.current)
      next unless claimed == 1

      p = arrivals_payload(shift, now.to_date, at)
      error = SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: url)
      next unless error
      Rails.logger.error("[vision] resumen #{shift}: #{error}")
      Setting.where(key: cfg[:sent_key]).update_all(value: "") # reintenta en el siguiente minuto
    end
  rescue StandardError => e
    Rails.logger.error("[vision] #{e.class}: #{e.message}")
  end

  # Revisión de "abrir" a la hora límite: una vez al día por checklist.
  ABRIR_CHECKS = { "abrir_manana" => "manana", "abrir_tarde" => "tarde" }.freeze
  ABRIR_STATE_KEY = "vision_abrir_state".freeze
  # Cuántas tareas pendientes se enlistan; el resto se resume en "y N más".
  ABRIR_MAX_LINES = 10

  # Hora límite para terminar ese checklist ese día (nil si no aplica: tarde en domingo).
  def abrir_deadline(checklist, day)
    shift = ABRIR_CHECKS.fetch(checklist)
    return nil if day.sunday? && shift == "tarde"
    AttendancePunch.scheduled_start(shift, day) + Setting.get(:vision_abrir_minutes).to_i.minutes
  end

  def tick_abrir(now)
    return unless Setting.get(:vision_abrir_check)
    day = now.to_date
    ABRIR_CHECKS.each_key do |checklist|
      at = abrir_deadline(checklist, day)
      next if at.nil? || now < at || now >= at + REPORT_WINDOW

      state = Processes::DayChecklist.new(checklist, day)
      next if state.total.zero?
      next unless mark_sent(checklist, day, key: ABRIR_STATE_KEY)

      p = abrir_payload(state, at)
      error = SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: procesos_url)
      next unless error
      Rails.logger.error("[vision] abrir #{checklist}: #{error}")
      unmark_sent(checklist, day, key: ABRIR_STATE_KEY) # reintenta en el siguiente minuto
    end
  end

  def abrir_text(state, at)
    lead = ShiftLead.includes(:barista).find_by(day: state.day, shift: state.shift)&.barista&.name
    title = state.day.sunday? ? "#{state.label} (domingo)" : state.label
    if state.complete?
      done_at = state.checks.values.filter_map(&:done_at).max
      parts = [ "✅ *#{title}* listo a tiempo" ]
      parts << "terminado #{clock(done_at)}" if done_at
      parts << "responsable: #{lead}" if lead
      return parts.join(" · ")
    end

    nobody = !AttendancePunch.exists?(day: state.day, shift: state.shift, kind: "entrada")
    lines = [ "⚠️ *#{title} sin terminar* (revisión de las #{clock(at)})" ]
    if nobody && state.done_count.zero?
      lines << "Nadie ha checado entrada y el checklist no ha empezado."
    else
      lines << [ ("Responsable: #{lead}" if lead), "van #{state.done_count} de #{state.total}" ].compact.join(" · ")
    end
    pending = state.tasks.reject { |t| state.done?(t) }
    lines << "*Faltan #{pending.size}:*"
    pending.first(ABRIR_MAX_LINES).each { |t| lines << "• #{t.title.delete_suffix('.')}" }
    lines << "• y #{pending.size - ABRIR_MAX_LINES} más" if pending.size > ABRIR_MAX_LINES
    lines.join("\n")
  end

  # Sin terminar: encabezado corto + tabla con ❌ / ✅ por tarea (primero las que
  # faltan, luego las hechas con su hora). Completo: una sola línea.
  # text = respaldo si Slack no acepta la tabla.
  def abrir_payload(state, at)
    text = abrir_text(state, at)
    return { text: text, blocks: nil } if state.complete?

    lead = ShiftLead.includes(:barista).find_by(day: state.day, shift: state.shift)&.barista&.name
    title = state.day.sunday? ? "#{state.label} (domingo)" : state.label
    pending, done = state.tasks.partition { |t| !state.done?(t) }
    nobody = !AttendancePunch.exists?(day: state.day, shift: state.shift, kind: "entrada")
    sub = [ ("Responsable: #{lead}" if lead), "revisión de las #{clock(at)}" ].compact.join(" · ")
    sub = "Nadie ha checado entrada · #{sub}" if nobody && state.done_count.zero?
    head = "⚠️ *#{title}: faltan #{pending.size} de #{state.total}*\n#{sub}"

    rows = [ [ "✓", "Tarea", "Hora" ].map { |h| StockAlert.bold_cell(h) } ]
    rows += pending.map { |t| [ StockAlert.text_cell("❌"), StockAlert.name_cell(task_title(t), bold: true), StockAlert.text_cell("—") ] }
    rows += done.map do |t|
      done_at = state.check_for(t)&.done_at
      [ StockAlert.text_cell("✅"), StockAlert.text_cell(task_title(t)), StockAlert.text_cell(done_at ? clock(done_at) : "") ]
    end
    blocks = [ StockAlert.section(head),
               { type: "table", column_settings: [ { align: "center" }, { is_wrapped: true }, { align: "right" } ], rows: rows } ]
    { text: text, blocks: blocks }
  end

  def task_title(task) = task.title.to_s.strip.delete_suffix(".")

  # Resumen de llegadas como tabla: Barista | Entrada | Estado (🟢 a tiempo, 🟡 tolerancia, 🔴 tarde).
  # text = respaldo si Slack no acepta la tabla.
  def arrivals_payload(shift, day, at = Time.zone.now)
    text = arrivals_text(shift, day, at)
    turno = ProcessTask.shift_name(shift, day)
    start = AttendancePunch.scheduled_start(shift, day)
    entradas = AttendancePunch.includes(:barista).where(day: day, shift: shift, kind: "entrada")
                              .chronological.to_a.uniq(&:barista_id)
    return { text: text, blocks: nil } if entradas.empty?

    head = "👁️ *Llegadas · #{turno}*\nEntrada #{clock(start)} · tolerancia #{Setting.get(:late_tolerance_minutes)} min"
    rows = [ %w[Barista Entrada Estado].map { |h| StockAlert.bold_cell(h) } ]
    rows += entradas.map do |p|
      icon, label = punctuality(shift, p.punched_at)
      [ StockAlert.name_cell(p.barista.name, bold: icon == "🔴"), StockAlert.text_cell(clock(p.punched_at)), StockAlert.text_cell("#{icon} #{label}") ]
    end
    blocks = [ StockAlert.section(head),
               { type: "table", column_settings: [ { is_wrapped: true }, { align: "right" }, { is_wrapped: true } ], rows: rows } ]
    abrir = Processes::DayChecklist.new(REPORTS.dig(shift, :abrir), day)
    if abrir.total.positive? && procesos_own_url.nil?
      faltan = abrir.total - abrir.done_count
      note = "#{abrir.complete? ? '✅' : '◻️'} #{abrir.label}: #{abrir.done_count} de #{abrir.total} hechas#{faltan.positive? ? ", faltan #{faltan}" : ''}"
      blocks << { type: "context", elements: [ { type: "mrkdwn", text: note } ] }
    end
    roll = roll_call_lines(shift, day)
    blocks << StockAlert.section(roll.join("\n")) if roll.any?
    { text: text, blocks: blocks }
  end

  # Último resumen del día (tarde de lunes a sábado; el único del domingo): quién descansa hoy
  # y quién debía trabajar y no ha checado en ningún turno. Quien descansa nunca sale como faltante.
  def last_report_of_day?(shift, day) = day.sunday? || shift == "tarde"

  def roll_call_lines(shift, day)
    return [] unless last_report_of_day?(shift, day)
    team = Barista.active.ordered.to_a
    resting, working = team.partition { |b| b.rests_on?(day) }
    checked = AttendancePunch.where(day: day, kind: "entrada").distinct.pluck(:barista_id)
    missing = working.reject { |b| checked.include?(b.id) }
    lines = []
    lines << "😴 Descansa#{'n' if resting.size > 1} hoy: #{resting.map(&:name).to_sentence(two_words_connector: ' y ', last_word_connector: ' y ')}" if resting.any?
    lines << "⚠️ Sin checar hoy: #{missing.map(&:name).to_sentence(two_words_connector: ' y ', last_word_connector: ' y ')}" if missing.any?
    lines
  end

  def arrivals_text(shift, day, at = Time.zone.now)
    turno = ProcessTask.shift_name(shift, day)
    start = AttendancePunch.scheduled_start(shift, day)
    entradas = AttendancePunch.includes(:barista).where(day: day, shift: shift, kind: "entrada")
                              .chronological.to_a.uniq(&:barista_id)
    lines = [ "👁️ *Llegadas · #{turno}* (entrada #{clock(start)}, tolerancia #{Setting.get(:late_tolerance_minutes)} min)" ]
    if entradas.empty?
      lines << "⚠️ Nadie ha checado entrada todavía (#{clock(at)})."
    else
      entradas.each do |p|
        icon, label = punctuality(shift, p.punched_at)
        lines << "#{icon} #{p.barista.name} · #{clock(p.punched_at)} · #{label}"
      end
    end
    abrir = Processes::DayChecklist.new(REPORTS.dig(shift, :abrir), day)
    # Con canal #procesos aparte, el avance del checklist ya no va en #checador.
    if abrir.total.positive? && procesos_own_url.nil?
      faltan = abrir.total - abrir.done_count
      lines << "#{abrir.complete? ? '✅' : '◻️'} #{abrir.label}: #{abrir.done_count} de #{abrir.total} hechas#{faltan.positive? ? ", faltan #{faltan}" : ''}"
    end
    lines.concat(roll_call_lines(shift, day))
    lines.join("\n")
  end

  def procesos_test_text
    ":white_check_mark: Vision conectado a este canal. Aquí avisaré cuando se complete cada checklist de cafetería y, a la hora límite, si Abrir mañana o Abrir tarde no están completos (con lo que falta)."
  end

  # Prueba desde Ajustes: lo de hoy hasta ahorita.
  def test_text(day = Date.current)
    lines = [ ":white_check_mark: Vision conectado. Aquí avisaré entradas, salidas y cuando se complete cada checklist de cafetería." ]
    punches = AttendancePunch.includes(:barista).where(day: day).chronological.to_a
    if punches.any?
      lines << "\n*Checadas de hoy*"
      punches.each do |p|
        lines << "#{p.kind == 'entrada' ? punctuality(p.shift, p.punched_at)[0] : '👋'} #{p.barista.name} · #{p.kind} · #{ProcessTask.shift_name(p.shift, p.day)} · #{clock(p.punched_at)}"
      end
    else
      lines << "\nHoy nadie ha checado todavía."
    end
    summary = Processes::DayChecklist.summary(day)[day]
    lines << "\n*Procesos de hoy*"
    ProcessTask::CHECKLISTS.each do |key, v|
      st = summary[key]
      lines << "#{st[:percent] == 100 ? '✅' : '◻️'} #{v[:label]}: #{st[:done]} de #{st[:total]}"
    end
    lines.join("\n")
  end

  # Antes de la hora de entrada: a tiempo. Dentro de la tolerancia (6:00-6:10): en tolerancia.
  # Después: tarde, contando desde la hora de entrada.
  def punctuality(shift, at)
    secs = at - AttendancePunch.scheduled_start(shift, at.to_date)
    return [ "🟢", "a tiempo" ] if secs.negative?
    mins = [ (secs / 60).floor, 1 ].max
    return [ "🟡", "en tolerancia (#{duration(mins)})" ] if mins <= Setting.get(:late_tolerance_minutes).to_i
    [ "🔴", "#{duration(mins)} tarde" ]
  end

  def clock(time) = time.in_time_zone.strftime("%-l:%M %p").sub("AM", "am").sub("PM", "pm")

  def duration(minutes)
    h, m = minutes.to_i.divmod(60)
    return "#{m} min" if h.zero?
    m.zero? ? "#{h} h" : "#{h} h #{m} min"
  end
end
