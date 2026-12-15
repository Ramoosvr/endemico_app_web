# Métricas: estimado de venta de la semana (ver Metrics::WeeklyForecast).
class MetricasController < ApplicationController
  require_section :metricas

  def index
    @f = Metrics::WeeklyForecast.new.call
  end
end
