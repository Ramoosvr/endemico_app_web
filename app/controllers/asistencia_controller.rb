# Backoffice > Asistencia: entradas, salidas y horas por barista, semana por semana.
class AsistenciaController < ApplicationController
  include ProcesosHelper

  before_action :require_admin!

  def index
    start = begin
      Date.iso8601(params[:semana].to_s)
    rescue Date::Error
      Date.current
    end
    @week_start = start.beginning_of_week(:monday)
    @days = (@week_start..(@week_start + 6)).to_a
    @report = Attendance::WeekReport.new(@days)
  end
end
