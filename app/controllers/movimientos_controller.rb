# Backoffice > Ingresos y egresos: todo el dinero que entró y salió desde el
# inicio (Finance::Movimientos), mes por mes.
class MovimientosController < ApplicationController
  require_section :movimientos

  FILTERS = { "todo" => "Todo", "ingresos" => "Ingresos", "egresos" => "Egresos" }.freeze

  def index
    @data = Finance::Movimientos.new.call
    @filter = FILTERS.key?(params[:ver]) ? params[:ver] : "todo"
    @months = @data.months
    @month_options = @months.map { |m| m[:month] }
    @month = @month_options.find { |m| m.strftime("%Y-%m") == params[:mes] }
    @months = @months.select { |m| m[:month] == @month } if @month
  end

  # Excel con todo desde el inicio, separado por efectivo, tarjeta y dólares.
  def excel
    data = Finance::MovimientosExcel.new.to_stream.read
    send_data data, filename: "endemico-ingresos-egresos-#{Date.current.iso8601}.xlsx",
                    type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  end

  private

  def show_row?(row)
    case @filter
    when "ingresos" then row.ingreso?
    when "egresos" then !row.ingreso?
    else true
    end
  end
  helper_method :show_row?
end
