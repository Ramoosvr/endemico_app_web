require "net/http"
require "openssl"

# @stockbot in Slack: Slack sends the mention to /api/v1/slack/events, the
# POS answers with the Claude agent (same tools as Backoffice → Agente) and
# replies in the message's thread.
#
# Ajustes: slack_bot_token (xoxb-…) and slack_signing_secret.
module SlackBot
  SLACK_FORMAT = <<~TXT.freeze
    Eres stockbot, el bot de inventario de Endémico. Contestas dentro de Slack a alguien del equipo que te etiquetó.
    Formato de Slack: *negritas* con un solo asterisco, listas con "• ", sin tablas ni encabezados con #.
    Sé breve (máximo unas 15 líneas). Usa las herramientas para dar datos reales del POS; si te piden qué pedir,
    agrupa por tienda y di cuánto pedir de cada cosa.
  TXT
  MAX_AGE = 5.minutes

  module_function

  def bot_token = Setting.get("slack_bot_token").to_s.strip.presence
  def signing_secret = Setting.get("slack_signing_secret").to_s.strip.presence

  # Slack signs every request: v0=HMAC_SHA256(secret, "v0:<timestamp>:<body>").
  def valid_signature?(body:, timestamp:, signature:)
    secret = signing_secret
    return false if secret.nil? || timestamp.blank? || signature.blank?
    return false if (Time.now.to_i - timestamp.to_i).abs > MAX_AGE.to_i

    expected = "v0=" + OpenSSL::HMAC.hexdigest("SHA256", secret, "v0:#{timestamp}:#{body}")
    ActiveSupport::SecurityUtils.secure_compare(expected, signature)
  end

  # Answers in the background: Slack wants a reply to its request in 3 s.
  def handle_mention_later(event)
    return if event["bot_id"].present?
    Thread.new do
      Rails.application.executor.wrap { handle_mention(event) }
    rescue StandardError => e
      Rails.logger.error("[slack-bot] #{e.class}: #{e.message}")
    end
  end

  def handle_mention(event)
    question = event["text"].to_s.gsub(/<@[A-Z0-9]+>/, "").strip
    thread = event["thread_ts"].presence || event["ts"]
    channel = event["channel"]

    answer =
      if question.blank?
        "¡Hola! Soy stockbot. Pregúntame lo que quieras del POS: qué hay que pedir, cómo van las ventas, el estimado de la semana…"
      else
        begin
          ClaudeAgent.new(nil).ask(question, extra_system: SLACK_FORMAT).presence || "No encontré qué contestar."
        rescue ClaudeAgent::NotConfigured => e
          ":warning: #{e.message}"
        rescue ClaudeAgent::APIError => e
          ":warning: No pude consultar al agente: #{e.message}"
        end
      end
    post(channel: channel, thread_ts: thread, text: answer)
  end

  def post(channel:, text:, thread_ts: nil)
    token = bot_token
    return Rails.logger.error("[slack-bot] falta el Bot Token en Ajustes") if token.nil?

    uri = URI("https://slack.com/api/chat.postMessage")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 10
    req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json; charset=utf-8", "Authorization" => "Bearer #{token}")
    req.body = { channel: channel, text: text, thread_ts: thread_ts }.compact.to_json
    res = JSON.parse(http.request(req).body) rescue {}
    Rails.logger.error("[slack-bot] chat.postMessage: #{res['error']}") unless res["ok"]
    res
  end
end
