# Números del reporte diario y semanal en JSON, para que el otro chat de
# Diego dibuje el tablero. Solo lectura: usa las mismas cuentas que el
# reporte de Slack (SalesReport::Numbers y Health) y nunca escribe nada.
#
#   GET /api/v1/reporte?fecha=2026-12-13          → un día (default: hoy)
#   GET /api/v1/reporte/semana?fecha=2026-12-13   → lunes a domingo de esa fecha
#
# Requiere un token con permiso "read" (Backoffice › API).
module Api
  module V1
    class ReportesController < BaseController
      before_action -> { require_scope!("read") }

      def day
        date = parse_date or return
        range = date.in_time_zone.all_day
        n = SalesReport::Numbers.new(range.begin, range.end).call
        prev_date = date - 7
        prev = numbers_for(prev_date)
        render json: {
          tipo: "dia",
          fecha: date.iso8601,
          dia: SalesReport::Builder::DAYS[date.wday],
          generado: Time.current.iso8601,
          **summary(n),
          comparacion: { contra: "#{SalesReport::Builder::DAYS[prev_date.wday]} pasado (#{prev_date.iso8601})",
                         **summary(prev).slice(:ventas, :utilidad_bruta, :margen, :tickets, :ticket_promedio),
                         cambio_pct: changes(n, prev) },
          pagos: payments(n),
          por_categoria: n[:by_kind].map { |k, v| { categoria: SalesReport::Numbers::KIND_LABELS[k] || k, venta: money(v) } },
          top_productos: products(n[:top_sellers]),
          top_utilidad: products(n[:top_profit]),
          venta_por_hora: n[:by_hour].map { |hr, v| { hora: hr, venta: money(v) } },
          corte: corte(range),
          revision: checks(range),
          sin_receta: n[:missing_recipe].map { |name, qty| { producto: name, piezas: qty } }
        }
      end

      def week
        date = parse_date or return
        monday = date.beginning_of_week(:monday)
        sunday = monday + 6
        n = SalesReport::Numbers.new(monday.in_time_zone.beginning_of_day, sunday.in_time_zone.end_of_day).call
        prev = SalesReport::Numbers.new((monday - 7).in_time_zone.beginning_of_day, (sunday - 7).in_time_zone.end_of_day).call
        days = (monday..sunday).map do |d|
          dn = numbers_for(d)
          pn = numbers_for(d - 7)
          { fecha: d.iso8601, dia: SalesReport::Builder::DAYS[d.wday],
            **summary(dn).slice(:ventas, :utilidad_bruta, :margen, :tickets, :ticket_promedio),
            ventas_semana_pasada: money(pn[:revenue]),
            cambio_pct: pct_change(dn[:revenue], pn[:revenue]) }
        end
        range = monday.in_time_zone.beginning_of_day..sunday.in_time_zone.end_of_day
        render json: {
          tipo: "semana",
          desde: monday.iso8601,
          hasta: sunday.iso8601,
          generado: Time.current.iso8601,
          **summary(n),
          comparacion: { contra: "semana pasada (#{(monday - 7).iso8601} a #{(sunday - 7).iso8601})",
                         **summary(prev).slice(:ventas, :utilidad_bruta, :margen, :tickets, :ticket_promedio),
                         cambio_pct: changes(n, prev) },
          dias: days,
          pagos: payments(n),
          top_productos: products(n[:top_sellers]),
          top_utilidad: products(n[:top_profit]),
          revision: checks(range)
        }
      end

      private

      def parse_date
        return Date.current if params[:fecha].blank?
        date = Date.iso8601(params[:fecha].to_s)
        return date if date <= Date.current && date >= Date.new(2025, 1, 1)
        render(json: { error: "bad_request", detail: "fecha fuera de rango" }, status: :bad_request) && nil
      rescue Date::Error
        render(json: { error: "bad_request", detail: "fecha debe ser YYYY-MM-DD" }, status: :bad_request) && nil
      end

      def numbers_for(date)
        r = date.in_time_zone.all_day
        SalesReport::Numbers.new(r.begin, r.end).call
      end

      def summary(n)
        {
          ventas: money(n[:revenue]),
          utilidad_bruta: money(n[:profit]),
          margen: n[:margin]&.to_f,
          costo_insumos: money(n[:sale_cost]),
          cortesias: { piezas: n[:courtesy_items], costo: money(n[:courtesy_cost]) },
          merma: money(n[:merma]),
          merma_por_motivo: n[:merma_by_motive].to_h.map { |k, v| { motivo: k, costo: money(v) } },
          tickets: n[:orders],
          ticket_promedio: money(n[:ticket]),
          piezas: n[:items],
          pedidos_baristas: { pedidos: n[:staff_orders], venta: money(n[:staff_revenue]) },
          reembolsos: n[:refunds]
        }
      end

      def changes(n, prev)
        { ventas: pct_change(n[:revenue], prev[:revenue]),
          utilidad_bruta: pct_change(n[:profit], prev[:profit]),
          tickets: pct_change(n[:orders], prev[:orders]),
          ticket_promedio: pct_change(n[:ticket], prev[:ticket]) }
      end

      def payments(n)
        total = n[:revenue].to_d
        n[:by_payment].map do |k, v|
          { metodo: SalesReport::Numbers::PAYMENT_LABELS[k] || k.to_s.capitalize, monto: money(v),
            pct: total.positive? ? (v.to_d / total * 100).round(1).to_f : nil }
        end
      end

      def products(list)
        list.map { |r| { producto: r[:name], piezas: r[:qty], venta: money(r[:income]), utilidad: money(r[:profit]) } }
      end

      def corte(range)
        CashCount.cierres.where(created_at: range).order(:created_at).includes(:user).map do |c|
          { turno: c.shift, hora: c.created_at.in_time_zone.strftime("%H:%M"), quien: c.user&.name,
            cuadra: c.cuadra?, diferencia_efectivo: money(c.cash_difference),
            stock_no_cuadra: c.stock_mismatches.map { |r| r["name"] || r["code"] }.compact,
            nota: (c.notes.to_s.truncate(200) unless c.cuadra?) }
        end
      end

      def checks(range)
        SalesReport::Health.new(range.begin, range.end).call.map do |c|
          { ok: c.ok, titulo: c.title, detalles: c.details }
        end
      end

      def pct_change(now, before)
        return nil unless before.to_d.positive?
        ((now.to_d - before.to_d) / before.to_d * 100).round(1).to_f
      end

      def money(v) = v.to_d.round(2).to_f
    end
  end
end
