# Un corte de caja no se guarda si el conteo de stock no cuadra (Diego 23 dic).
# Cuando ya recontaron y piden autorización, le llega a Bedelia por mensaje
# directo de ROZ con dos botones: autorizar (el stock queda como lo contaron) o
# que cuenten otra vez. Si fue ella quien contó, le llega al dueño.
# Sin token de ROZ, o si Slack no deja mandar el directo, va por el webhook de
# ROZ mencionándola; los botones solo le funcionan a quien autoriza.
module CorteBot
  AUTHORIZE = "corte_autorizar".freeze
  REJECT = "corte_rechazar".freeze

  module_function

  # { id: "U…", name: "Bedelia" }
  def approver_for(attempt)
    approver_users.include?(attempt.user.name) ? owner : approver
  end

  # Usuarios del POS de quien autoriza (Bedelia tiene dos).
  def approver_users = Setting.get("corte_approver_users").to_s.downcase.split(",").map(&:strip)

  def approver = { id: slack_id("corte_approver_mention"), name: Setting.get("corte_approver_name").to_s }
  def owner = { id: slack_id("roz_owner_mention"), name: "Diego" }
  def slack_id(key) = Setting.get(key).to_s[/[UW][A-Z0-9]{6,}/]

  def requested(attempt)
    return if Rails.env.test?
    to = approver_for(attempt)
    text = text(attempt)
    blocks = blocks(attempt)
    Thread.new do
      Rails.application.executor.wrap { deliver(to, text, blocks) }
    rescue StandardError => e
      Rails.logger.error("[corte] #{e.class}: #{e.message}")
    end
  end

  def deliver(to, text, blocks)
    token = Setting.get("roz_bot_token").to_s.strip
    if token.present? && to[:id]
      res = SlackNotifier.api("chat.postMessage", { channel: to[:id], text: text, blocks: blocks }, token: token)
      return if res["ok"]
      Rails.logger.error("[corte] directo a #{to[:name]}: #{res['error']}")
    end
    mention = to[:id] ? "<@#{to[:id]}> " : ""
    error = SlackNotifier.post(mention + text, url: SlackNotifier.roz_url, blocks: [ StockAlert.section(mention + text), blocks.last ])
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

  def handles?(payload) = action(payload)&.fetch("action_id", nil).in?([ AUTHORIZE, REJECT ])
  def action(payload) = Array(payload["actions"]).first

  # La firma de Slack ya se revisó en el controlador.
  def handle_interaction(payload)
    act = action(payload)
    attempt = StockCountAttempt.find_by(id: act["value"]) or return
    who = [ approver_for(attempt), owner ].find { |a| a[:id] && a[:id] == payload.dig("user", "id") }
    url = payload["response_url"].to_s
    return reply(url, "Solo #{approver_for(attempt)[:name]} puede autorizar este corte.", replace: false) unless who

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

  def reply(url, text, replace: true)
    return unless url.start_with?(SlackNotifier::HOST_PREFIX)
    error = SlackNotifier.post(text, url: url, replace_original: replace, response_type: replace ? nil : "ephemeral")
    Rails.logger.error("[corte] respuesta: #{error}") if error
  end

  def escape(text) = text.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
end
