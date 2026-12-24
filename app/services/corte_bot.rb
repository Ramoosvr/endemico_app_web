# Un corte de caja no se guarda si el conteo de stock no cuadra (Diego 23 dic).
# Cuando ya recontaron y piden autorización, ROZ la pone en su canal
# (#inventario-y-compras) etiquetando a Bedelia, con dos botones: autorizar (el
# stock queda como lo contaron) o que cuenten otra vez. Siempre autoriza ella,
# aunque haya contado ella misma (Diego 23 dic: es la head barista). Los botones
# solo le funcionan a ella y al dueño, como respaldo. Al dueño se le etiqueta
# nada más para que se entere.
module CorteBot
  AUTHORIZE = "corte_autorizar".freeze
  REJECT = "corte_rechazar".freeze
  MONEY_AUTHORIZE = "caja_autorizar".freeze
  MONEY_REJECT = "caja_rechazar".freeze
  MISSING_KEY = "corte_missing_sent".freeze

  module_function

  # { id: "U…", name: "Bedelia" }
  def approver = { id: slack_id("corte_approver_mention"), name: Setting.get("corte_approver_name").to_s }

  # Usuarios del POS de quien autoriza (Bedelia tiene dos).
  def approver_users = Setting.get("corte_approver_users").to_s.downcase.split(",").map(&:strip)

  def owner = { id: slack_id("roz_owner_mention"), name: "Diego" }
  def slack_id(key) = Setting.get(key).to_s[/[UW][A-Z0-9]{6,}/]

  def requested(attempt)
    return if Rails.env.test?
    to = approver
    text = text(attempt)
    blocks = blocks(attempt)
    Thread.new do
      Rails.application.executor.wrap { deliver(to, text, blocks) }
    rescue StandardError => e
      Rails.logger.error("[corte] #{e.class}: #{e.message}")
    end
  end

  # Con el token de ROZ; si falla, por su webhook (mismo canal y mismos botones).
  def deliver(to, text, blocks, tag_owner: true)
    text = "<@#{to[:id]}> #{text}" if to[:id]
    text += "\n👀 Aviso para <@#{owner[:id]}>: autoriza #{to[:name]}, tú no tienes que hacer nada." if tag_owner && owner[:id]
    blocks = [ StockAlert.section(text), blocks.last ]
    token, channel = Roz.bot
    if token
      res = SlackNotifier.api("chat.postMessage", { channel: channel, text: text, blocks: blocks }, token: token)
      return if res["ok"]
      Rails.logger.error("[corte] #{res['error']}")
    end
    error = SlackNotifier.post(text, url: SlackNotifier.roz_url, blocks: blocks)
    Rails.logger.error("[corte] #{error}") if error
  end

  def text(attempt)
    tries = attempt.earlier_tries.size
    [ "🔒 *Piden autorizar un corte que no cuadra* · #{attempt.corte_label}",
      *attempt.rows.map { |r| "• #{escape(StockCountAttempt.detail([ r ]))}" },
      "Contó *#{escape(attempt.user.name.capitalize)}* · Motivo: #{escape(attempt.reason)}",
      ("Antes ya lo habían intentado #{tries} #{tries == 1 ? 'vez' : 'veces'}." if tries.positive?) ].compact.join("\n")
  end

  def blocks(attempt)
    [ StockAlert.section(text(attempt)),
      { type: "actions", elements: [
        button("Autorizar", AUTHORIZE, attempt, "primary"),
        button("Que cuenten otra vez", REJECT, attempt, nil)
      ] } ]
  end

  def button(label, action, attempt, style)
    { type: "button", action_id: action, value: attempt.id.to_s, style: style, text: { type: "plain_text", text: label } }.compact
  end

  def handles?(payload) = action(payload)&.fetch("action_id", nil).in?([ AUTHORIZE, REJECT, MONEY_AUTHORIZE, MONEY_REJECT ])
  def action(payload) = Array(payload["actions"]).first

  # La firma de Slack ya se revisó en el controlador.
  def handle_interaction(payload)
    act = action(payload)
    return handle_money(payload, act) if act["action_id"].in?([ MONEY_AUTHORIZE, MONEY_REJECT ])
    attempt = StockCountAttempt.find_by(id: act["value"]) or return
    who = [ approver, owner ].find { |a| a[:id] && a[:id] == payload.dig("user", "id") }
    url = payload["response_url"].to_s
    return unless who # si lo toca alguien más, no pasa nada (Diego: sin aviso)

    if act["action_id"] == AUTHORIZE
      attempt.authorize!(by: who[:name], user: User.find_by(name: who == owner ? "diego" : approver_users))
      reply(url, "#{text(attempt)}\n✅ *#{who[:name]} autorizó.* El inventario ya quedó como lo contaron y pueden guardar el corte.")
    else
      attempt.reject!(by: who[:name])
      reply(url, "#{text(attempt)}\n↩️ *#{who[:name]} pidió que cuenten otra vez.*")
    end
  rescue StockCountAttempt::Stale => e
    attempt.reject!(by: "El sistema") if e.is_a?(StockCountAttempt::Moved)
    reply(url, "#{text(attempt)}\n⚠️ #{e.message}")
  end

  # ── Dinero (Diego 23 dic: autoriza Bedelia; a él y a Emma les llega aviso) ──

  def money_requested(attempt)
    in_background { deliver(approver, money_text(attempt), money_blocks(attempt), tag_owner: false) }
  end

  def money_text(attempt)
    tries = attempt.earlier_tries.size
    [ "💵 *Piden autorizar un corte: el dinero no cuadra* · #{attempt.corte_label}",
      *attempt.rows.map { |r| "• #{escape(MoneyCountAttempt.detail([ r ]))}" },
      "Contó *#{escape(attempt.user.name.capitalize)}* · Motivo: #{escape(attempt.reason)}",
      ("Antes ya lo habían intentado #{tries} #{tries == 1 ? 'vez' : 'veces'}." if tries.positive?) ].compact.join("\n")
  end

  def money_blocks(attempt)
    [ StockAlert.section(money_text(attempt)),
      { type: "actions", elements: [
        button("Autorizar", MONEY_AUTHORIZE, attempt, "primary"),
        button("Que cuenten otra vez", MONEY_REJECT, attempt, nil)
      ] } ]
  end

  def handle_money(payload, act)
    attempt = MoneyCountAttempt.find_by(id: act["value"]) or return
    who = [ approver, owner ].find { |a| a[:id] && a[:id] == payload.dig("user", "id") } or return
    url = payload["response_url"].to_s
    if act["action_id"] == MONEY_AUTHORIZE
      attempt.authorize!(by: who[:name])
      money_authorized(attempt)
      reply(url, "#{money_text(attempt)}\n✅ *#{who[:name]} autorizó.* Ya pueden guardar el corte con esa diferencia.")
    else
      attempt.reject!(by: who[:name])
      reply(url, "#{money_text(attempt)}\n↩️ *#{who[:name]} pidió que cuenten otra vez.*")
    end
  rescue MoneyCountAttempt::Stale => e
    reply(url, "#{money_text(attempt)}\n⚠️ #{e.message}")
  end

  # Aviso por mensaje directo a cada quien; si no se puede, en el canal etiquetándolo.
  def money_authorized(attempt)
    text = [ "💵 *Se autorizó un corte que no cuadró* · #{attempt.corte_label}",
             *attempt.rows.map { |r| "• #{escape(MoneyCountAttempt.detail([ r ]))}" },
             "Contó *#{escape(attempt.user.name.capitalize)}* · Autorizó *#{escape(attempt.resolved_by)}* · Motivo: #{escape(attempt.reason)}" ].join("\n")
    in_background { notice_ids.each { |id| notify(id, text, direct: true) } }
  end

  # ── Falta un corte ──

  MORNING_LIMIT = 15
  NIGHT_LIMIT = 22

  # Lo llama el scheduler cada minuto. Una vez por turno: a las 15:00 si no se
  # ha cerrado la mañana y a las 22:00 si no se cerró la tarde (con ventas).
  def tick(now: Time.zone.now)
    return unless Setting.get("corte_missing_enabled")
    shift = missing_shift(now) or return
    key = "#{now.to_date.iso8601}:#{shift}"
    Setting.find_or_create_by!(key: MISSING_KEY) { |s| s.value = "" }
    claimed = Setting.where(key: MISSING_KEY).where("value IS NULL OR value <> ?", key).update_all(value: key, updated_at: Time.current)
    return unless claimed == 1
    notify(approver[:id], "🧾 *Falta el corte de cierre de la #{shift == 'manana' ? 'mañana' : 'tarde'}.* Háganlo en Caja › Cierre. Mientras no se haga, las ventas se van sumando al siguiente corte.")
  end

  def missing_shift(now)
    from, shift = if now.hour >= NIGHT_LIMIT then [ now.change(hour: MORNING_LIMIT), "tarde" ]
    elsif now.hour >= MORNING_LIMIT && now.hour < 17 then [ now.beginning_of_day, "manana" ]
    end
    return unless from
    last = CashCount.cierres.where(created_at: ..now).maximum(:created_at)
    return if last && last >= from
    shift if Order.completed.where(completed_at: [ last, now.beginning_of_day ].compact.max..now).exists?
  end

  def notice_ids = Setting.get("corte_notice_mentions").to_s.scan(/[UW][A-Z0-9]{6,}/)

  def notify(id, text, direct: false)
    tagged = id ? "<@#{id}> #{text}" : text
    token, channel = Roz.bot
    [ (id if direct), channel ].compact.each do |dest|
      break unless token
      res = SlackNotifier.api("chat.postMessage", { channel: dest, text: dest == channel ? tagged : text }, token: token)
      return if res["ok"]
      Rails.logger.error("[corte] #{dest == channel ? 'canal' : 'directo'}: #{res['error']}")
    end
    error = SlackNotifier.post(tagged, url: SlackNotifier.roz_url)
    Rails.logger.error("[corte] #{error}") if error
  end

  def in_background(&block)
    return if Rails.env.test?
    Thread.new do
      Rails.application.executor.wrap(&block)
    rescue StandardError => e
      Rails.logger.error("[corte] #{e.class}: #{e.message}")
    end
  end

  def reply(url, text)
    return unless url.start_with?(SlackNotifier::HOST_PREFIX)
    error = SlackNotifier.post(text, url: url, replace_original: true)
    Rails.logger.error("[corte] respuesta: #{error}") if error
  end

  def escape(text) = text.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
end
