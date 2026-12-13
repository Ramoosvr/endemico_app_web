class ReporteDiarioController < ApplicationController
  before_action :require_admin!

  # Vista previa del reporte que se guarda en Drive (solo lee datos).
  def show
    @date = parse_date(params[:fecha]) || Time.zone.today
    @weekly = params[:semana].present?
    @report = @weekly ? SalesReport::Builder.week(@date) : SalesReport::Builder.day(@date)
    @last = SalesReport::Sender.last_result
    @google_user = SalesReport::Sender.google_user
  end

  # "Guardar en Drive ahora": vuelve a generar ese día (reemplaza el Doc).
  def create
    date = parse_date(params[:fecha]) || Time.zone.today
    result = SalesReport::Sender.deliver(date, reason: "manual (#{current_user.name})", force_slack: params[:slack].present?)
    if result[:error]
      redirect_to reporte_diario_path(fecha: date.iso8601), alert: "Hubo un problema: #{result[:error]}"
    else
      redirect_to reporte_diario_path(fecha: date.iso8601), notice: [ ("Guardado en Drive." if result[:day]), ("Mandado a Slack." if result[:slack]) ].compact.join(" ").presence || "Listo."
    end
  end

  private

  def parse_date(value)
    Date.iso8601(value.to_s)
  rescue ArgumentError
    nil
  end
end
