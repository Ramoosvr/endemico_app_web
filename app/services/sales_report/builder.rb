module SalesReport
  # Arma el reporte (diario o semanal) en HTML sencillo, que Google Docs
  # convierte a documento tal cual. Solo lee datos.
  class Builder
    DAYS = %w[domingo lunes martes miércoles jueves viernes sábado].freeze
    MONTHS = %w[enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre].freeze
    GREEN = "#1e7b34".freeze
    RED = "#b3261e".freeze
    GRAY = "#6b6b6b".freeze

    def self.day(date) = new.day(date)
    def self.week(date) = new.week(date)

    def self.day_title(date) = "Reporte diario #{date.iso8601} (#{DAYS[date.wday]})"
    def self.week_title(monday) = "Resumen semanal #{monday.iso8601} a #{(monday + 6).iso8601}"

    def self.long_date(date) = "#{DAYS[date.wday]} #{date.day} de #{MONTHS[date.month - 1]}"

    # -------- Diario --------

    def day(date)
      range = date.in_time_zone.all_day
      n = Numbers.new(range.begin, range.end).call
      prev = Numbers.new((date - 7).in_time_zone.beginning_of_day, (date - 7).in_time_zone.end_of_day).call
      checks = Health.new(range.begin, range.end).call

      html = +""
      html << h1("Endémico · #{self.class.long_date(date).capitalize}")
      html << headline(n, prev, "el #{DAYS[(date - 7).wday]} pasado")
      html << status_line(checks)
      html << h2("Resumen") << summary_table(n, prev, "#{DAYS[(date - 7).wday].capitalize} pasado")
      html << h2("Ventas")
      html << sales_table(n)
      html << h2("Utilidad")
      html << profit_table(n)
      html << h2("Lo más vendido")
      html << products_table(n[:top_sellers])
      html << h2("Lo que más dejó")
      html << products_table(n[:top_profit])
      html << h2("Por hora") << hours_table(n[:by_hour]) if n[:by_hour].any?
      html << h2("Revisión del POS")
      html << checks_html(checks)
      html << footer
      { kind: :day, date: date, title: self.class.day_title(date), html: wrap(html), numbers: n, prev: prev, checks: checks }
    end

    # -------- Semanal (lunes a domingo) --------

    def week(date)
      monday = date.beginning_of_week(:monday)
      sunday = monday + 6
      from = monday.in_time_zone.beginning_of_day
      to = sunday.in_time_zone.end_of_day
      n = Numbers.new(from, to).call
      prev = Numbers.new((monday - 7).in_time_zone.beginning_of_day, (sunday - 7).in_time_zone.end_of_day).call
      days = (monday..sunday).map { |d| [ d, Numbers.new(d.in_time_zone.beginning_of_day, d.in_time_zone.end_of_day).call ] }
      prev_days = (monday - 7..sunday - 7).map { |d| Numbers.new(d.in_time_zone.beginning_of_day, d.in_time_zone.end_of_day).call[:revenue] }
      checks = Health.new(from, to).call

      html = +""
      html << h1("Endémico · Semana del #{monday.day} de #{MONTHS[monday.month - 1]} al #{sunday.day} de #{MONTHS[sunday.month - 1]}")
      html << headline(n, prev, "la semana pasada")
      html << status_line(checks)
      html << h2("Resumen") << summary_table(n, prev, "Semana pasada")
      html << h2("Día por día")
      html << days_table(days, prev_days)
      html << h2("Ventas")
      html << sales_table(n)
      html << h2("Utilidad de la semana")
      html << profit_table(n)
      html << h2("Lo más vendido")
      html << products_table(n[:top_sellers])
      html << h2("Lo que más dejó")
      html << products_table(n[:top_profit])
      html << h2("Revisión del POS en la semana")
      html << checks_html(checks)
      html << footer
      { kind: :week, date: monday, title: self.class.week_title(monday), html: wrap(html), numbers: n, prev: prev, checks: checks,
        days: days, prev_days: prev_days }
    end

    def money(v)
      v = v.to_d.round
      sign = v.negative? ? "−" : ""
      "#{sign}$#{v.abs.to_i.to_s.reverse.scan(/\d{1,3}/).join(',').reverse}"
    end

    def pct_change(now, before)
      return nil unless before.to_d.positive?
      ((now.to_d - before.to_d) / before.to_d * 100).round
    end

    private

    def headline(n, prev, prev_label)
      if n[:orders].zero?
        return p("<b>Sin ventas registradas.</b>")
      end
      change = pct_change(n[:revenue], prev[:revenue])
      vs = if change.nil?
        ""
      else
        color = change >= 0 ? GREEN : RED
        " <span style=\"color:#{color}\">(#{change >= 0 ? '+' : ''}#{change}% vs #{prev_label}: #{money(prev[:revenue])})</span>"
      end
      +"" << p("<span style=\"font-size:20pt\"><b>#{money(n[:revenue])}</b></span> de venta#{vs}") <<
        p("<b>#{n[:orders]}</b> pedidos · ticket promedio <b>#{money(n[:ticket])}</b> · <b>#{n[:items]}</b> piezas") <<
        p("Utilidad bruta <b>#{money(n[:profit])}</b>#{n[:margin] ? " (#{n[:margin]}% de la venta)" : ''}")
    end

    def sales_table(n)
      rows = n[:by_payment].map { |k, v| [ Numbers::PAYMENT_LABELS[k] || k.to_s.capitalize, money(v), share(v, n[:revenue]) ] }
      rows << [ "<b>Total</b>", "<b>#{money(n[:revenue])}</b>", "" ]
      out = table([ "Método", "Venta", "%" ], rows)
      if n[:by_kind].any?
        out << "<p></p>" << table([ "Categoría", "Venta", "%" ],
                     n[:by_kind].sort_by { |_, v| -v }.map { |k, v| [ Numbers::KIND_LABELS[k] || k, money(v), share(v, n[:revenue]) ] })
      end
      extras = []
      extras << "#{n[:staff_orders]} pedido(s) de baristas a costo (#{money(n[:staff_revenue])}, ya incluidos)" if n[:staff_orders].positive?
      extras << "#{n[:refunds]} pedido(s) reembolsado(s), no cuentan" if n[:refunds].positive?
      out << note(extras.join(" · ")) if extras.any?
      out
    end

    def profit_table(n)
      rows = [
        [ "Venta", money(n[:revenue]) ],
        [ "− Insumos de lo vendido", money(-n[:sale_cost]) ],
        [ "− Cortesías y pruebas (#{n[:courtesy_items]} pza)", money(-n[:courtesy_cost]) ],
        [ "− Merma", money(-n[:merma]) ],
        [ "<b>= Utilidad bruta</b>", "<b>#{money(n[:profit])}</b>#{n[:margin] ? " (#{n[:margin]}%)" : ''}" ]
      ]
      out = table([ "Concepto", "Monto" ], rows)
      if n[:merma_by_motive].present?
        out << note("Merma por motivo: " + n[:merma_by_motive].map { |k, v| "#{h(k)} #{money(v)}" }.join(" · "))
      end
      out << note("Costos de Matriz por lo que cada venta sacó del inventario. Aún no resta renta, sueldos ni comisión de Clip.")
      if n[:missing_recipe].any?
        out << note("⚠️ Sin receta (cuentan $0 de costo): " + n[:missing_recipe].map { |k, v| "#{h(k)} (#{v})" }.join(", "))
      end
      out
    end

    def products_table(list)
      return p("—") if list.empty?
      table([ "Producto", "Pzas", "Venta", "Utilidad" ],
            list.map { |r| [ h(r[:name]), r[:qty], money(r[:income]), money(r[:profit]) ] })
    end

    def hours_table(hours)
      table([ "Hora", "Venta" ], hours.map { |hr, v| [ format("%02d:00", hr), money(v) ] })
    end

    # Una fila por cosa, con la misma columna de comparación (para gráficas).
    def summary_table(n, prev, prev_label)
      rows = [
        [ "Ventas", money(n[:revenue]), money(prev[:revenue]), change_cell(n[:revenue], prev[:revenue]) ],
        [ "Utilidad bruta", money(n[:profit]), money(prev[:profit]), change_cell(n[:profit], prev[:profit]) ],
        [ "Margen", pct(n[:margin]), pct(prev[:margin]), "" ],
        [ "Tickets (pedidos)", n[:orders], prev[:orders], change_cell(n[:orders], prev[:orders]) ],
        [ "Ticket promedio", money(n[:ticket]), money(prev[:ticket]), change_cell(n[:ticket], prev[:ticket]) ],
        [ "Piezas", n[:items], prev[:items], change_cell(n[:items], prev[:items]) ],
        [ "Cortesías (pza)", n[:courtesy_items], prev[:courtesy_items], "" ]
      ]
      table([ "Concepto", "Actual", prev_label, "Cambio" ], rows)
    end

    def change_cell(now, before)
      c = pct_change(now, before)
      return "" if c.nil?
      "<span style=\"color:#{c >= 0 ? GREEN : RED}\">#{c >= 0 ? '+' : ''}#{c}%</span>"
    end

    def pct(v) = v.nil? ? "—" : "#{v}%"

    def days_table(days, prev_days)
      rows = days.each_with_index.map do |(d, n), i|
        [ "#{DAYS[d.wday].capitalize} #{d.day}", n[:orders], money(n[:revenue]), money(n[:ticket]), money(n[:profit]), pct(n[:margin]),
          money(prev_days[i]), change_cell(n[:revenue], prev_days[i]) ]
      end
      tot = days.map(&:last)
      revenue = tot.sum { |n| n[:revenue] }
      profit = tot.sum { |n| n[:profit] }
      orders = tot.sum { |n| n[:orders] }
      rows << [ "<b>Total</b>", "<b>#{orders}</b>", "<b>#{money(revenue)}</b>", "", "<b>#{money(profit)}</b>",
                revenue.positive? ? pct((profit / revenue * 100).round(1)) : "—", money(prev_days.sum), change_cell(revenue, prev_days.sum) ]
      best = days.max_by { |_, n| n[:revenue] }
      out = table([ "Día", "Tickets", "Venta", "Ticket prom.", "Utilidad", "Margen", "Semana pasada", "Cambio" ], rows)
      out << note("Mejor día: #{DAYS[best[0].wday]} #{best[0].day} con #{money(best[1][:revenue])}.") if best && best[1][:revenue].positive?
      out
    end

    def status_line(checks)
      bad = checks.count { |c| !c.ok }
      p(bad.zero? ? "Revisión del POS: <b style=\"color:#{GREEN}\">✅ todo en orden</b>" : "Revisión del POS: <b style=\"color:#{RED}\">⚠️ #{bad} punto(s) a revisar</b> (detalle al final)")
    end

    def checks_html(checks)
      bad = checks.count { |c| !c.ok }
      out = p(bad.zero? ? "<b style=\"color:#{GREEN}\">✅ Todo en orden.</b>" : "<b style=\"color:#{RED}\">⚠️ #{bad} punto(s) a revisar.</b>")
      out << "<ul>"
      checks.each do |c|
        out << "<li>#{c.ok ? '✅' : '⚠️'} #{h(c.title)}"
        if c.details.any?
          out << "<ul>" << c.details.map { |d| "<li><span style=\"color:#{GRAY}\">#{h(d)}</span></li>" }.join << "</ul>"
        end
        out << "</li>"
      end
      out << "</ul>"
    end

    def footer
      note("Generado por el POS el #{Time.current.strftime('%d/%m/%Y a las %H:%M')} (hora de Mazatlán). Solo lectura: no cambia ventas ni inventario.")
    end

    def wrap(body)
      "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body style=\"font-family:Arial,sans-serif;font-size:11pt\">#{body}</body></html>"
    end

    def h1(text) = "<h1>#{h(text)}</h1>"
    def h2(text) = "<h2>#{h(text)}</h2>"
    def p(html) = "<p>#{html}</p>"
    def note(html) = "<p style=\"color:#{GRAY};font-size:9pt\">#{html}</p>"
    def h(text) = ERB::Util.html_escape(text.to_s)

    def table(headers, rows)
      head = headers.map { |x| "<th style=\"text-align:left;background:#f1efe9;padding:4px 8px\">#{x}</th>" }.join
      body = rows.map { |r| "<tr>" + r.map { |c| "<td style=\"padding:4px 8px\">#{c}</td>" }.join + "</tr>" }.join
      "<table style=\"border-collapse:collapse\" border=\"1\" cellpadding=\"4\"><tr>#{head}</tr>#{body}</table>"
    end

    def share(v, total)
      total.to_d.positive? ? "#{(v.to_d / total * 100).round}%" : ""
    end
  end
end
