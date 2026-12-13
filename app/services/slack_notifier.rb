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

  # metribot (daily stock estimate): its own Slack app/webhook when set, so
  # it shows as "metribot"; otherwise the stockbot webhook.
  def self.metribot_url
    url = Setting.get("metribot_webhook_url").to_s.strip
    url.start_with?(HOST_PREFIX) ? url : webhook_url
  end

  # Synchronous. Returns nil when it worked, or the error text.
  # blocks: optional Slack Block Kit layout; text is the notification preview.
  def self.post(text, url: webhook_url, blocks: nil)
    return "Falta la URL del webhook de Slack (empieza con #{HOST_PREFIX})" if url.blank?
    uri = URI(url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 5
    res = http.post(uri.path, { text: text, blocks: blocks }.compact.to_json, "Content-Type" => "application/json")
    res.is_a?(Net::HTTPSuccess) ? nil : "Slack respondió #{res.code}: #{res.body.to_s.truncate(120)}"
  rescue StandardError => e
    "#{e.class}: #{e.message}"
  end

  # Con bloques (tabla); si Slack rechaza el diseño, manda solo el texto
  # para que el aviso nunca se pierda. nil cuando funcionó, o el error.
  def self.post_with_fallback(text, blocks: nil, url: webhook_url)
    error = post(text, url: url, blocks: blocks)
    return nil if error.nil? || blocks.nil?
    Rails.logger.error("[slack] bloques rechazados, mando solo texto: #{error}")
    post(text, url: url)
  end

  # Fire and forget.
  def self.post_later(text, blocks: nil)
    url = webhook_url
    return if url.blank? || Rails.env.test?
    Thread.new do
      error = post_with_fallback(text, blocks: blocks, url: url)
      Rails.logger.error("[slack] #{error}") if error
    end
  end
end
