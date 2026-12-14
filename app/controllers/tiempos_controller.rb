# Tiempos: cuánto tardan en salir las bebidas, por bebida y por turno (solo admins).
class TiemposController < ApplicationController
  before_action :require_admin!

  PERIODS = { "hoy" => 0, "7" => 6, "30" => 29 }.freeze

  def index
    today = Time.zone.today
    @period = params[:periodo].presence_in(PERIODS.keys + [ "rango" ]) || "7"
    if @period == "rango"
      @from = parse_date(params[:desde]) || today - 6
      @to = parse_date(params[:hasta]) || today
      @from, @to = @to, @from if @from > @to
    else
      @from = today - PERIODS[@period]
      @to = today
    end
    @t = Metrics::PrepTimes.new(from: @from, to: @to).call
  end

  private

  def parse_date(value)
    Date.iso8601(value.to_s)
  rescue ArgumentError
    nil
  end
end
