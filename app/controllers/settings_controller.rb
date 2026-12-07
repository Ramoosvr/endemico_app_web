class SettingsController < ApplicationController
  before_action :require_admin!

  def index
    @settings = Setting.all_with_defaults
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
    low = Ingredient.active.where("min_stock > 0 AND stock <= min_stock").order(:supplier, :name).limit(30)
    lines = low.map do |i|
      [ "• *#{i.name}*: #{StockAlert.fmt(i.stock)} #{i.unit} (mínimo #{StockAlert.fmt(i.min_stock)})",
        *StockAlert.detail_lines(i, i.stock).map { |l| "    #{l}" } ].join("\n")
    end
    text = ":white_check_mark: Endémico POS conectado. Aquí llegarán los avisos de stock."
    text += "\n\nAhora mismo están en su mínimo o abajo:\n#{lines.join("\n")}" if lines.any?
    error = SlackNotifier.post(text)
    if error
      redirect_to ajustes_path(anchor: "slack"), alert: "No se pudo mandar a Slack: #{error}"
    else
      redirect_to ajustes_path(anchor: "slack"), notice: "Mensaje de prueba enviado a Slack."
    end
  end
end
