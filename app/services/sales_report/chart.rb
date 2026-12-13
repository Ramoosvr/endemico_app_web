module SalesReport
  # Dibuja el reporte como imagen (tablero) para Slack: 4 tarjetas arriba,
  # gráfica de barras (ventas y utilidad por hora o por día), tabla, lo más
  # vendido y la revisión del POS. Se arma en SVG y libvips lo pasa a PNG.
  class Chart
    W = 1000
    PAD = 32
    INK = "#2b2118".freeze
    MUTED = "#7a6f66".freeze
    LINE = "#e8e2d8".freeze
    CARD = "#f7f3ec".freeze
    SALES = "#b5532e".freeze   # ventas (terracota de Endémico)
    PROFIT = "#5f8a5a".freeze  # utilidad
    GOOD = "#1e7b34".freeze
    BAD = "#b3261e".freeze
    FONT = "DejaVu Sans, Arial, sans-serif".freeze

    def self.png(report) = new(report).png

    def initialize(report)
      @r = report
      @n = report[:numbers]
      @prev = report[:prev]
      @week = report[:kind] == :week
      @b = Builder.new
    end

    def png
      require "vips"
      # Nuestro propio SVG (no viene de un usuario): se permite el cargador.
      Vips.block("VipsForeignLoadSvg", false)
      Vips::Image.svgload_buffer(svg, scale: 2).write_to_buffer(".png")
    end

    def svg
      @y = PAD
      @out = +""
      title
      tiles
      chart
      table
      top_products
      checks
      footer
      height = @y + PAD
      %(<svg xmlns="http://www.w3.org/2000/svg" width="#{W}" height="#{height}" viewBox="0 0 #{W} #{height}" font-family="#{FONT}">) +
        %(<rect width="#{W}" height="#{height}" fill="#ffffff"/>) + @out + "</svg>"
    end

    private

    def title
      text = if @week
        last = @r[:date] + 6
        "Semana del #{@r[:date].day}#{" de #{Builder::MONTHS[@r[:date].month - 1]}" if @r[:date].month != last.month} al #{last.day} de #{Builder::MONTHS[last.month - 1]}"
      else
        Builder.long_date(@r[:date]).capitalize
      end
      t(PAD, @y + 26, "Endémico · #{text}", size: 26, weight: 700)
      t(PAD, @y + 50, @week ? "Resumen semanal de ventas y utilidad" : "Reporte diario de ventas y utilidad", size: 15, fill: MUTED)
      @y += 76
    end

    def tiles
      prev_label = @week ? "vs semana pasada" : "vs #{Builder::DAYS[(@r[:date] - 7).wday]} pasado"
      tiles = [
        [ "Ventas", money(@n[:revenue]), change(@n[:revenue], @prev[:revenue], prev_label) ],
        [ "Utilidad bruta", money(@n[:profit]), [ @n[:margin] ? "Margen #{@n[:margin]}%" : "—", MUTED ] ],
        [ "Tickets", @n[:orders].to_s, [ "Ticket promedio #{money(@n[:ticket])}", MUTED ] ],
        best_tile
      ]
      gap = 16
      w = (W - 2 * PAD - 3 * gap) / 4.0
      tiles.each_with_index do |(label, value, (sub, color)), i|
        x = PAD + i * (w + gap)
        @out << %(<rect x="#{x}" y="#{@y}" width="#{w}" height="104" rx="14" fill="#{CARD}"/>)
        t(x + 18, @y + 30, label, size: 14, fill: MUTED)
        t(x + 18, @y + 66, value, size: 28, weight: 700)
        t(x + 18, @y + 90, sub, size: 13, fill: color || MUTED)
      end
      @y += 128
    end

    def best_tile
      if @week
        best = Array(@r[:days]).max_by { |_, x| x[:revenue] }
        return [ "Mejor día", "—", [ "", MUTED ] ] unless best && best[1][:revenue].positive?
        [ "Mejor día", "#{Builder::DAYS[best[0].wday].capitalize} #{best[0].day}", [ money(best[1][:revenue]), MUTED ] ]
      else
        hour, amount = @n[:by_hour].max_by { |_, v| v }
        return [ "Mejor hora", "—", [ "", MUTED ] ] unless hour
        [ "Mejor hora", format("%d:00", hour), [ money(amount), MUTED ] ]
      end
    end

    # Barras de ventas y utilidad, por día (semana) o por hora (día).
    def series
      if @week
        Array(@r[:days]).map { |d, x| [ "#{Builder::DAYS[d.wday][0, 3].capitalize} #{d.day}", x[:revenue], x[:profit] ] }
      else
        hours = @n[:by_hour]
        return [] if hours.empty?
        (hours.keys.min..hours.keys.max).map { |h| [ format("%d:00", h), hours.fetch(h, 0), nil ] }
      end
    end

    def chart
      data = series
      return if data.empty?
      t(PAD, @y + 18, @week ? "Ventas y utilidad por día" : "Ventas por hora", size: 17, weight: 700)
      legend_x = W - PAD - 220
      legend(legend_x, @y + 12, SALES, "Ventas")
      legend(legend_x + 110, @y + 12, PROFIT, "Utilidad") if @week
      top = @y + 40
      h = 220
      max = [ data.map { |_, a, b| [ a.to_d, b.to_d ].max }.max.to_f, 1.0 ].max
      left = PAD + 56
      right = W - PAD
      4.times do |k|
        v = max * (k + 1) / 4
        yy = top + h - h * (k + 1) / 4.0
        @out << %(<line x1="#{left}" y1="#{yy}" x2="#{right}" y2="#{yy}" stroke="#{LINE}"/>)
        t(left - 8, yy + 4, short_money(v), size: 11, fill: MUTED, anchor: "end")
      end
      @out << %(<line x1="#{left}" y1="#{top + h}" x2="#{right}" y2="#{top + h}" stroke="#{MUTED}"/>)
      slot = (right - left) / data.size.to_f
      bar = [ slot * (@week ? 0.34 : 0.6), 46 ].min
      data.each_with_index do |(label, sales, profit), i|
        cx = left + slot * i + slot / 2
        bars = profit.nil? ? [ [ sales, SALES ] ] : [ [ sales, SALES ], [ profit, PROFIT ] ]
        bars.each_with_index do |(v, color), j|
          bh = h * [ v.to_f, 0 ].max / max
          x = cx - bars.size * bar / 2.0 + j * bar
          @out << %(<rect x="#{x}" y="#{top + h - bh}" width="#{bar - 3}" height="#{bh}" rx="3" fill="#{color}"/>)
        end
        t(cx, top + h + 18, label, size: 12, fill: MUTED, anchor: "middle")
        t(cx, top + h - h * sales.to_f / max - 6, short_money(sales), size: 11, fill: INK, anchor: "middle") if sales.to_f.positive?
      end
      @y = top + h + 44
    end

    def table
      rows = if @week
        Array(@r[:days]).map { |d, x| [ "#{Builder::DAYS[d.wday].capitalize} #{d.day}", money(x[:revenue]), money(x[:profit]), x[:orders].to_s ] } +
          [ [ "Total", money(@n[:revenue]), money(@n[:profit]), @n[:orders].to_s ] ]
      else
        @n[:by_payment].map { |k, v| [ Numbers::PAYMENT_LABELS[k] || k.to_s, money(v), "", "" ] } +
          [ [ "Total", money(@n[:revenue]), money(@n[:profit]), @n[:orders].to_s ] ]
      end
      t(PAD, @y + 18, @week ? "Día por día" : "Por método de pago", size: 17, weight: 700)
      @y += 32
      cols = [ PAD + 12, PAD + 420, PAD + 640, W - PAD - 12 ]
      header = [ @week ? "Día" : "Método", "Ventas", "Utilidad", "Tickets" ]
      @out << %(<rect x="#{PAD}" y="#{@y}" width="#{W - 2 * PAD}" height="30" rx="6" fill="#{CARD}"/>)
      header.each_with_index { |hd, i| t(cols[i], @y + 20, hd, size: 13, weight: 700, fill: MUTED, anchor: i.zero? ? "start" : "end") }
      @y += 30
      rows.each_with_index do |row, ri|
        total = ri == rows.size - 1
        row.each_with_index { |c, i| t(cols[i], @y + 21, c, size: 14, weight: total ? 700 : 400, anchor: i.zero? ? "start" : "end") }
        @out << %(<line x1="#{PAD}" y1="#{@y + 30}" x2="#{W - PAD}" y2="#{@y + 30}" stroke="#{LINE}"/>)
        @y += 30
      end
      @y += 22
    end

    def top_products
      list = @n[:top_sellers]
      return if list.empty?
      t(PAD, @y + 18, "Lo más vendido", size: 17, weight: 700)
      @y += 30
      max = list.map { |r| r[:income].to_f }.max.to_f
      list.each do |r|
        t(PAD + 12, @y + 20, "#{r[:name]} (#{r[:qty]})", size: 14)
        bw = max.positive? ? 360 * r[:income].to_f / max : 0
        @out << %(<rect x="#{PAD + 380}" y="#{@y + 8}" width="#{bw}" height="16" rx="4" fill="#{SALES}" opacity="0.85"/>)
        t(W - PAD - 12, @y + 21, "#{money(r[:income])} · deja #{money(r[:profit])}", size: 13, fill: MUTED, anchor: "end")
        @y += 28
      end
      @y += 18
    end

    def checks
      bad = @r[:checks].reject(&:ok)
      t(PAD, @y + 18, "Revisión del POS", size: 17, weight: 700)
      @y += 30
      if bad.empty?
        t(PAD + 12, @y + 20, "✔ Todo en orden: descuentos, recetas, stock, Matriz y corte.", size: 15, fill: GOOD, weight: 700)
        @y += 30
      else
        bad.each do |c|
          t(PAD + 12, @y + 20, "⚠ #{c.title}".truncate(95), size: 14, fill: BAD, weight: 700)
          @y += 24
          c.details.first(3).each do |d|
            t(PAD + 34, @y + 18, d.truncate(105), size: 13, fill: MUTED)
            @y += 22
          end
        end
      end
      @y += 10
    end

    def footer
      t(PAD, @y + 14, "Utilidad bruta = venta − insumos (Matriz) − cortesías − merma. Sin renta, sueldos ni comisión de Clip.", size: 11, fill: MUTED)
      @y += 20
    end

    def legend(x, y, color, label)
      @out << %(<rect x="#{x}" y="#{y - 10}" width="14" height="14" rx="3" fill="#{color}"/>)
      t(x + 20, y + 2, label, size: 13, fill: MUTED)
    end

    def change(now, before, label)
      c = @b.pct_change(now, before)
      return [ "Sin dato #{label}", MUTED ] if c.nil?
      [ "#{c >= 0 ? '▲ +' : '▼ '}#{c}% #{label}", c >= 0 ? GOOD : BAD ]
    end

    def money(v) = @b.money(v)

    def short_money(v)
      v = v.to_f
      v >= 1000 ? "$#{(v / 1000).round(1).to_s.sub(/\.0\z/, '')}k" : "$#{v.round}"
    end

    def t(x, y, text, size: 14, weight: 400, fill: INK, anchor: "start")
      @out << %(<text x="#{x.round(1)}" y="#{y.round(1)}" font-size="#{size}" font-weight="#{weight}" fill="#{fill}" text-anchor="#{anchor}">#{ERB::Util.html_escape(text.to_s)}</text>)
    end
  end
end
