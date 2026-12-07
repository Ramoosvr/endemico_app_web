# Métricas: estimado de venta de la semana (ver Metrics::WeeklyForecast).
class MetricasController < ApplicationController
  before_action :require_admin!

  def index
    @f = Metrics::WeeklyForecast.new.call
  end
end
