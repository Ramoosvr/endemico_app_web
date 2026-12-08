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

  # Synchronous. Returns nil when it worked, or the error text.
  def self.post(text, url: webhook_url)
    return "Falta la URL del webhook de Slack (empieza con #{HOST_PREFIX})" if url.blank?
    uri = URI(url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 5
    res = http.post(uri.path, { text: text }.to_json, "Content-Type" => "application/json")
    res.is_a?(Net::HTTPSuccess) ? nil : "Slack respondió #{res.code}: #{res.body.to_s.truncate(120)}"
  rescue StandardError => e
    "#{e.class}: #{e.message}"
  end

  # Fire and forget.
  def self.post_later(text)
    url = webhook_url
    return if url.blank? || Rails.env.test?
    Thread.new do
      error = post(text, url: url)
      Rails.logger.error("[slack] #{error}") if error
    end
  end
end
