require "net/http"

# Sends messages to Slack through an Incoming Webhook (Ajustes → Slack).
# Never blocks or breaks a sale: posts run in a background thread and any
# error is only logged.
class SlackNotifier
  HOST_PREFIX = "https://hooks.slack.com/".freeze

  def self.webhook_url
    url = Setting.get("slack_webhook_url").to_s.strip
    url.start_with?(HOST_PREFIX) ? url : nil
  end

  def self.configured?
    webhook_url.present?
  end

  # Cada bot con su propia app/webhook de Slack para que llegue con su nombre:
  #   Edna (slack_webhook_url): insumos en su mínimo.
  #   ROZ (metribot_webhook_url): confirma compras (llegadas y recordatorios).
  #   Chef (chef_webhook_url): qué hay que preparar.
  # Sin webhook propio, ROZ y Chef usan el de Edna.
  def self.own_url(key)
    url = Setting.get(key).to_s.strip
    url.start_with?(HOST_PREFIX) ? url : nil
  end

  def self.roz_url = own_url("metribot_webhook_url") || webhook_url
  def self.chef_url = own_url("chef_webhook_url") || webhook_url
  def self.metribot_url = roz_url

  # Synchronous. Returns nil when it worked, or the error text.
  # blocks: optional Slack Block Kit layout; text is the notification preview.
  def self.post(text, url: webhook_url, blocks: nil, **extra)
    return "Falta la URL del webhook de Slack (empieza con #{HOST_PREFIX})" if url.blank?
    uri = URI(url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 5
    res = http.post(uri.path, { text: text, blocks: blocks, **extra }.compact.to_json, "Content-Type" => "application/json")
    res.is_a?(Net::HTTPSuccess) ? nil : "Slack respondió #{res.code}: #{res.body.to_s.truncate(120)}"
  rescue StandardError => e
    "#{e.class}: #{e.message}"
  end

  # Con bloques (tabla); si Slack rechaza el diseño, prueba con retry_blocks
  # (p. ej. la misma tabla sin la foto) y al final manda solo el texto
  # para que el aviso nunca se pierda. nil cuando funcionó, o el error.
  def self.post_with_fallback(text, blocks: nil, url: webhook_url, retry_blocks: nil)
    error = post(text, url: url, blocks: blocks)
    return nil if error.nil? || blocks.nil?
    if retry_blocks.present?
      Rails.logger.error("[slack] bloques rechazados, pruebo sin la imagen: #{error}")
      error = post(text, url: url, blocks: retry_blocks)
      return nil if error.nil?
    end
    Rails.logger.error("[slack] bloques rechazados, mando solo texto: #{error}")
    post(text, url: url)
  end

  # Web API de Slack con el token de un bot (chat.postMessage, chat.update).
  # Devuelve el JSON de Slack; si falla, { "ok" => false, "error" => "…" }.
  def self.api(method, body, token:)
    uri = URI("https://slack.com/api/#{method}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 8
    res = http.post(uri.path, body.to_json, "Content-Type" => "application/json; charset=utf-8",
                                            "Authorization" => "Bearer #{token}")
    JSON.parse(res.body.to_s)
  rescue StandardError => e
    { "ok" => false, "error" => "#{e.class}: #{e.message}" }
  end

  # Fire and forget.
  def self.post_later(text, blocks: nil, url: webhook_url, retry_blocks: nil)
    return if url.blank? || Rails.env.test?
    Thread.new do
      error = post_with_fallback(text, blocks: blocks, url: url, retry_blocks: retry_blocks)
      Rails.logger.error("[slack] #{error}") if error
    end
  end
end
