class SettingsController < ApplicationController
  before_action :require_admin!

  def index
    @settings = Setting.all_with_defaults
    @baristas = Barista.ordered.includes(:passkeys).to_a
  end

  def update
    submitted = params.fetch(:settings, {}).permit(*Setting::DEFAULTS.keys).to_h
    submitted.each do |key, value|
      next unless Setting::DEFAULTS.key?(key)
      Setting.set(key, value)
    end
    redirect_to ajustes_path, notice: "Ajustes guardados."
  end

  # Sends a test message plus the insumos already below their mínimo.
  def slack_test
    intro = ":white_check_mark: Endémico POS conectado. Aquí llegarán los avisos de stock."
    payload = StockAlert.list_payload(intro: intro)
    error =
      if payload
        SlackNotifier.post_with_fallback(payload[:text], blocks: payload[:blocks])
      else
        SlackNotifier.post("#{intro}\n\nAhorita ningún insumo está en su mínimo.")
      end
    if error
      redirect_to ajustes_path(anchor: "slack"), alert: "No se pudo mandar a Slack: #{error}"
    else
      redirect_to ajustes_path(anchor: "slack"), notice: "Mensaje de prueba enviado a Slack."
    end
  end

  # Sends today's stock estimate now (the same message that goes out each morning).
  def daily_report_test
    tarde = params[:turno] == "tarde"
    error = DailyStockReport.deliver(shift: tarde ? :tarde : :manana)
    if error
      redirect_to ajustes_path(anchor: "slack"), alert: "No se pudo mandar a Slack: #{error}"
    else
      redirect_to ajustes_path(anchor: "slack"), notice: "Estimado de stock #{tarde ? 'de la tarde' : 'de hoy'} enviado a Slack."
    end
  end
end
