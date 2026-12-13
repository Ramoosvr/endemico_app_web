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
    return redirect_to(ajustes_path, notice: "Ajustes guardados.") if params[:probar].blank?

    # "Guardar y probar": guarda y manda el aviso de prueba en un solo clic.
    error, ok = params[:probar] == "minimos" ? send_slack_test : send_daily_report_test(params[:probar] == "tarde")
    if error
      redirect_to ajustes_path(anchor: "slack"), alert: "Guardado, pero no se pudo mandar a Slack: #{error}"
    else
      redirect_to ajustes_path(anchor: "slack"), notice: "Guardado. #{ok}"
    end
  end

  # Sends a test message plus the insumos already below their mínimo.
  def slack_test
    error, ok = send_slack_test
    redirect_to ajustes_path(anchor: "slack"), **(error ? { alert: "No se pudo mandar a Slack: #{error}" } : { notice: ok })
  end

  # Sends today's stock estimate now (the same message that goes out each morning).
  def daily_report_test
    error, ok = send_daily_report_test(params[:turno] == "tarde")
    redirect_to ajustes_path(anchor: "slack"), **(error ? { alert: "No se pudo mandar a Slack: #{error}" } : { notice: ok })
  end

  private

  # [error, mensaje de éxito]
  def send_slack_test
    intro = ":white_check_mark: Endémico POS conectado. Aquí llegarán los avisos de stock."
    payload = StockAlert.list_payload(intro: intro)
    error =
      if payload
        SlackNotifier.post_with_fallback(payload[:text], blocks: payload[:blocks])
      else
        SlackNotifier.post("#{intro}\n\nAhorita ningún insumo está en su mínimo.")
      end
    [ error, "Mensaje de prueba enviado a Slack: revisa el canal." ]
  end

  def send_daily_report_test(tarde)
    error = DailyStockReport.deliver(shift: tarde ? :tarde : :manana)
    [ error, "Estimado #{tarde ? 'de la tarde' : 'de hoy'} enviado a Slack: revisa el canal." ]
  end
end
