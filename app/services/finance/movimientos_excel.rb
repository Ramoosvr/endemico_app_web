module Finance
  # Excel de Ingresos y egresos desde el inicio, separado por forma de pago
  # (efectivo, tarjeta, dólares y otros). Usa lo mismo que la pantalla
  # (Finance::Movimientos), pero reparte cada peso en su forma de pago: las
  # ventas del día se separan pedido por pedido (también los pagos divididos).
  #
  #   Finance::MovimientosExcel.new.to_stream.read  # => bytes del .xlsx
  class MovimientosExcel
    BUCKETS = { efectivo: "Efectivo", tarjeta: "Tarjeta", dolares: "Dólares", otros: "Otros" }.freeze
    # Los sobres son el efectivo semanal guardado: cuentan como efectivo.
    METHOD_BUCKET = { "efectivo" => :efectivo, "sobres" => :efectivo, "tarjeta" => :tarjeta,
                      "dolares" => :dolares, "dolares_sobres" => :dolares, "transferencia" => :otros, "app" => :otros }.freeze
    KIND_LABELS = {
      venta: "Ventas", externo: "Efectivo agregado a caja", reembolso: "Devoluciones de proveedores",
      proveedor: "Pagos a proveedores", retiro: "Retiros de caja y sobres", devolucion: "Devoluciones de ventas"
    }.freeze
    INGRESO_KINDS = Movimientos::INGRESOS
    EGRESO_KINDS = (KIND_LABELS.keys - INGRESO_KINDS).freeze

    # amounts: { efectivo: 100, tarjeta: 50, … } siempre en positivo; ingreso? dice el signo.
    Entry = Struct.new(:at, :kind, :concept, :detail, :amounts, :orders, :usd, keyword_init: true) do
      def ingreso? = INGRESO_KINDS.include?(kind)
      def total = amounts.values.sum
      def date = at.in_time_zone.to_date
      def methods_label = amounts.select { |_, v| v.nonzero? }.keys.map { |b| BUCKETS[b] }.join(" + ")
    end

    COLORS = { brand: "A8502F", ink: "2B1A10", soft: "F6EDE3", line: "D8CFC4", green: "3F6B3A", red: "A23B2A" }.freeze
    # Sin comillas: caxlsx no las escapa en el XML. Los ceros se ven como "-".
    MONEY = "$#,##0.00;[Red]-$#,##0.00;-".freeze
    USD = '\U\S$#,##0.00;-\U\S$#,##0.00;-'.freeze

    def initialize(now: Time.current)
      @now = now
    end

    def entries
      @entries ||= (ventas + otros_movimientos).sort_by(&:at)
    end

    def to_stream
      build.to_stream
    end

    private

    # --- Datos -------------------------------------------------------------

    def bucket_amounts(by_method)
      by_method.each_with_object(empty_amounts) do |(m, v), h|
        next if m == "cortesía"
        h[METHOD_BUCKET.fetch(m, :otros)] += v.to_d
      end
    end

    def empty_amounts = BUCKETS.keys.index_with { 0.to_d }

    def ventas
      orders = Order.where(status: %w[completed refunded]).where.not(completed_at: nil)
                    .select(:id, :status, :total, :payment_method, :payment_splits, :completed_at, :usd_received)
      orders.group_by { |o| o.completed_at.in_time_zone.to_date }.filter_map do |_, list|
        amounts = empty_amounts
        count = 0
        usd = 0.to_d
        list.each do |o|
          paid = bucket_amounts(o.amounts_by_method)
          next if paid.values.sum.zero?
          count += 1
          paid.each { |b, v| amounts[b] += v }
          usd += o.usd_received.to_d if o.payment_method == "dolares"
        end
        next if amounts.values.sum.zero?
        Entry.new(at: list.map(&:completed_at).max, kind: :venta, concept: "Ventas del día",
                  detail: "#{count} #{count == 1 ? 'pedido' : 'pedidos'}", amounts: amounts, orders: count, usd: usd)
      end
    end

    def otros_movimientos
      Movimientos.new.call.rows.reject { |r| r.kind == :venta }.map do |r|
        by_method =
          case r.kind
          when :externo, :retiro then { "efectivo" => r.amount }
          when :proveedor then { r.record.paid_with.to_s => r.amount }
          when :reembolso then { r.record.returned_to.to_s => r.amount }
          when :devolucion then r.record.amounts_by_method
          else { "otro" => r.amount }
          end
        Entry.new(at: r.at, kind: r.kind, concept: r.label, detail: r.detail.to_s, amounts: bucket_amounts(by_method))
      end
    end

    def sum_by(list, ingreso)
      list.select { |e| e.ingreso? == ingreso }.each_with_object(empty_amounts) do |e, h|
        e.amounts.each { |b, v| h[b] += v }
      end
    end

    # --- Libro ---------------------------------------------------------------

    def build
      pkg = Axlsx::Package.new
      pkg.use_shared_strings = true
      wb = pkg.workbook
      @s = styles(wb.styles)

      resumen(wb)
      por_mes(wb)
      BUCKETS.each do |bucket, label|
        list = entries.select { |e| e.amounts[bucket].nonzero? }
        next if bucket == :otros && list.empty?
        por_forma(wb, bucket, label, list)
      end
      ventas_por_dia(wb)
      todos(wb)
      pkg
    end

    def styles(st)
      border = { style: :thin, color: COLORS[:line] }
      {
        title:    st.add_style(b: true, sz: 18, fg_color: COLORS[:brand]),
        subtitle: st.add_style(sz: 11, fg_color: "7A6A5D", i: true),
        section:  st.add_style(b: true, sz: 13, fg_color: COLORS[:ink]),
        head:     st.add_style(b: true, bg_color: COLORS[:brand], fg_color: "FFFFFF", border: border,
                               alignment: { horizontal: :center, vertical: :center, wrap_text: true }),
        group:    st.add_style(b: true, bg_color: "7A3B22", fg_color: "FFFFFF", border: border,
                               alignment: { horizontal: :center }),
        text:     st.add_style(border: border, alignment: { vertical: :top, wrap_text: true }),
        label:    st.add_style(b: true, border: border),
        date:     st.add_style(format_code: "dd/mm/yyyy", border: border, alignment: { horizontal: :left, vertical: :top }),
        int:      st.add_style(format_code: "#,##0", border: border, alignment: { vertical: :top }),
        money:    st.add_style(format_code: MONEY, border: border, alignment: { vertical: :top }),
        usd:      st.add_style(format_code: USD, border: border, alignment: { vertical: :top }),
        in:       st.add_style(format_code: MONEY, fg_color: COLORS[:green], border: border, alignment: { vertical: :top }),
        out:      st.add_style(format_code: MONEY, fg_color: COLORS[:red], border: border, alignment: { vertical: :top }),
        tlabel:   st.add_style(b: true, bg_color: COLORS[:soft], border: border),
        tmoney:   st.add_style(b: true, bg_color: COLORS[:soft], format_code: MONEY, border: border),
        tint:     st.add_style(b: true, bg_color: COLORS[:soft], format_code: "#,##0", border: border),
        tusd:     st.add_style(b: true, bg_color: COLORS[:soft], format_code: USD, border: border),
        tblank:   st.add_style(bg_color: COLORS[:soft], border: border),
        note:     st.add_style(sz: 10, fg_color: "5A4A3E", alignment: { wrap_text: true, vertical: :top })
      }
    end

    # Fórmula nuestra. caxlsx escapa todo lo que empieza con "=" (los textos que
    # escriben los usuarios siguen escapados); solo estas celdas se dejan como fórmula.
    Formula = Struct.new(:expr)
    def f(expr) = Formula.new(expr)

    def add(ws, values = [], **opts)
      escape = values.map { |v| !v.is_a?(Formula) }
      ws.add_row values.map { |v| v.is_a?(Formula) ? v.expr : v }, escape_formulas: escape, **opts
    end

    def col(i) = Axlsx.col_ref(i)
    def fmt_day(d) = d.strftime("%d/%m/%Y")

    def header_block(ws, title, subtitle, width)
      add ws, [ title ], style: @s[:title], height: 26
      add ws, [ subtitle ], style: @s[:subtitle]
      ws.merge_cells("A1:#{col(width - 1)}1")
      ws.merge_cells("A2:#{col(width - 1)}2")
      add ws, []
    end

    def period_text
      start = entries.first&.date
      range = start ? "Del #{fmt_day(start)} al #{fmt_day(@now.to_date)}" : "Sin movimientos todavía"
      "#{range} · generado el #{@now.strftime('%d/%m/%Y %H:%M')}"
    end

    # Fila de totales con fórmulas SUM y su valor ya calculado (para que se vea
    # bien aunque el visor no recalcule, p. ej. la vista previa del iPad).
    def totals_row(ws, first, last, cols, label: "Total", label_col: 0, styles_for: {}, width:, values: {})
      row = Array.new(width)
      formulas = Array.new(width)
      row_styles = Array.new(width) { @s[:tblank] }
      row[label_col] = label
      row_styles[label_col] = @s[:tlabel]
      cols.each do |c|
        row[c] = f("=SUM(#{col(c)}#{first}:#{col(c)}#{last})")
        formulas[c] = values[c].to_d.round(2).to_s("F") if values.key?(c)
        row_styles[c] = styles_for[c] || @s[:tmoney]
      end
      add ws, row, style: row_styles, formula_values: formulas
    end

    # 1) Resumen ----------------------------------------------------------------
    def resumen(wb)
      wb.add_worksheet(name: "Resumen") do |ws|
        header_block(ws, "Endémico · Ingresos y egresos", period_text, 6)
        inc = sum_by(entries, true)
        egr = sum_by(entries, false)
        keys = BUCKETS.keys
        heads = [ "" ] + BUCKETS.values.map { |l| l == "Dólares" ? "Dólares (en pesos)" : l } + [ "Total" ]

        add ws, [ "Totales por forma de pago" ], style: @s[:section]
        add ws, heads, style: @s[:head], height: 30
        r_in = ws.rows.size + 1
        add ws, [ "Ingresos" ] + keys.map { |k| inc[k] } + [ f("=SUM(B#{r_in}:E#{r_in})") ],
                   style: [ @s[:label] ] + [ @s[:in] ] * 5, formula_values: [ nil ] * 5 + [ inc.values.sum.to_s("F") ]
        r_out = r_in + 1
        add ws, [ "Egresos" ] + keys.map { |k| egr[k] } + [ f("=SUM(B#{r_out}:E#{r_out})") ],
                   style: [ @s[:label] ] + [ @s[:out] ] * 5, formula_values: [ nil ] * 5 + [ egr.values.sum.to_s("F") ]
        net = keys.map { |k| inc[k] - egr[k] } + [ inc.values.sum - egr.values.sum ]
        add ws, [ "Neto (lo que quedó)" ] + (0..4).map { |i| f("=#{col(i + 1)}#{r_in}-#{col(i + 1)}#{r_out}") },
                   style: [ @s[:tlabel] ] + [ @s[:tmoney] ] * 5, formula_values: [ nil ] + net.map { |v| v.to_s("F") }
        add ws, []

        concept_table(ws, "Ingresos por concepto", INGRESO_KINDS, true, heads)
        add ws, []
        concept_table(ws, "Egresos por concepto", EGRESO_KINDS, false, heads)
        add ws, []

        add ws, [ "Cómo leer este archivo" ], style: @s[:section]
        notes.each do |n|
          add ws, [ n ], style: @s[:note], height: 30
          ws.merge_cells("A#{ws.rows.size}:F#{ws.rows.size}")
        end
        ws.column_widths 30, 16, 16, 18, 16, 18
      end
    end

    def concept_table(ws, title, kinds, ingreso, heads)
      add ws, [ title ], style: @s[:section]
      add ws, [ "Concepto" ] + heads[1..], style: @s[:head], height: 30
      first = ws.rows.size + 1
      kinds.each do |kind|
        a = sum_by(entries.select { |e| e.kind == kind }, ingreso)
        r = ws.rows.size + 1
        add ws, [ KIND_LABELS[kind] ] + BUCKETS.keys.map { |k| a[k] } + [ f("=SUM(B#{r}:E#{r})") ],
                   style: [ @s[:text] ] + [ ingreso ? @s[:in] : @s[:out] ] * 5,
                   formula_values: [ nil ] * 5 + [ a.values.sum.to_s("F") ]
      end
      last = ws.rows.size
      all = sum_by(entries.select { |e| kinds.include?(e.kind) }, ingreso)
      values = BUCKETS.keys.each_with_index.to_h { |k, i| [ i + 1, all[k] ] }.merge(5 => all.values.sum)
      totals_row(ws, first, last, (1..5).to_a, label: "Total #{ingreso ? 'ingresos' : 'egresos'}", width: 6, values: values)
    end

    def notes
      [
        "Ingresos: ventas cobradas, efectivo que se metió a la caja y no es venta, y dinero que un proveedor nos regresó.",
        "Egresos: pagos a proveedores, retiros de la caja o de los sobres y devoluciones de ventas (el día en que se devolvieron).",
        "Efectivo incluye la caja y los sobres (dinero semanal). Mover dinero de la caja a los sobres o al revés no cuenta: no entra ni sale del negocio.",
        "Dólares: lo cobrado en dólares, convertido a pesos con el tipo de cambio del día. En 'Ventas por día' también ves los dólares recibidos en billete.",
        "Otros: transferencias y pagos hechos desde la app de clientes. Las cortesías no cobran nada y no aparecen.",
        "Cada forma de pago tiene su hoja con el saldo acumulado. 'Todos los movimientos' tiene filtros para buscar por fecha, concepto o tipo."
      ]
    end

    # 2) Por mes --------------------------------------------------------------
    def por_mes(wb)
      wb.add_worksheet(name: "Por mes") do |ws|
        width = 16
        header_block(ws, "Ingresos y egresos por mes", period_text, width)
        names = BUCKETS.values + [ "Total" ]
        add ws, [ "" ] + [ "Ingresos" ] + [ "" ] * 4 + [ "Egresos" ] + [ "" ] * 4 + [ "Neto (ingresos − egresos)" ] + [ "" ] * 4,
                   style: @s[:group]
        g = ws.rows.size
        ws.merge_cells("B#{g}:F#{g}")
        ws.merge_cells("G#{g}:K#{g}")
        ws.merge_cells("L#{g}:P#{g}")
        add ws, [ "Mes" ] + names * 3, style: @s[:head], height: 30
        first = ws.rows.size + 1
        sums = Hash.new(0.to_d)
        entries.group_by { |e| e.date.beginning_of_month }.sort_by(&:first).each do |month, list|
          inc = sum_by(list, true)
          egr = sum_by(list, false)
          r = ws.rows.size + 1
          vals = BUCKETS.keys.map { |k| inc[k] } + [ f("=SUM(B#{r}:E#{r})") ] +
                 BUCKETS.keys.map { |k| egr[k] } + [ f("=SUM(G#{r}:J#{r})") ] +
                 (0..4).map { |i| f("=#{col(1 + i)}#{r}-#{col(6 + i)}#{r}") }
          cached = [ nil ] * 4 + [ inc.values.sum ] + [ nil ] * 4 + [ egr.values.sum ] +
                   BUCKETS.keys.map { |k| inc[k] - egr[k] } + [ inc.values.sum - egr.values.sum ]
          add ws, [ "#{ProcesosHelper::MESES[month.month - 1].capitalize} #{month.year}" ] + vals,
                     style: [ @s[:label] ] + [ @s[:in] ] * 5 + [ @s[:out] ] * 5 + [ @s[:money] ] * 5,
                     types: [ :string ] + [ nil ] * 15,
                     formula_values: [ nil ] + cached.map { |v| v&.to_s("F") }
          BUCKETS.keys.each_with_index do |k, i|
            sums[1 + i] += inc[k]
            sums[6 + i] += egr[k]
            sums[11 + i] += inc[k] - egr[k]
          end
          sums[5] += inc.values.sum
          sums[10] += egr.values.sum
          sums[15] += inc.values.sum - egr.values.sum
        end
        totals_row(ws, first, ws.rows.size, (1..15).to_a, label: "Total", width: width, values: sums)
        ws.column_widths 16, *([ 14 ] * 15)
        ws.sheet_view.pane { |p| p.top_left_cell = "B#{first}"; p.state = :frozen; p.x_split = 1; p.y_split = first - 1 }
      end
    end

    # 3) Una hoja por forma de pago ------------------------------------------
    def por_forma(wb, bucket, label, list)
      wb.add_worksheet(name: label) do |ws|
        header_block(ws, "#{label} · ingresos y egresos", period_text, 6)
        add ws, [ "Fecha", "Concepto", "Detalle", "Ingreso", "Egreso", "Saldo acumulado" ], style: @s[:head], height: 30
        first = ws.rows.size + 1
        saldo = 0.to_d
        tin = 0.to_d
        tout = 0.to_d
        list.each do |e|
          v = e.amounts[bucket]
          i = e.ingreso? ? v : 0.to_d
          o = e.ingreso? ? 0.to_d : v
          saldo += i - o
          tin += i
          tout += o
          r = ws.rows.size + 1
          formula = r == first ? f("=D#{r}-E#{r}") : f("=F#{r - 1}+D#{r}-E#{r}")
          add ws, [ e.date, e.concept, e.detail, i, o, formula ],
                     style: [ @s[:date], @s[:text], @s[:text], @s[:in], @s[:out], @s[:money] ],
                     types: [ :date, :string, :string, nil, nil, nil ],
                     formula_values: [ nil ] * 5 + [ saldo.to_s("F") ]
        end
        if list.any?
          totals_row(ws, first, ws.rows.size, [ 3, 4 ], width: 6, values: { 3 => tin, 4 => tout })
          r = ws.rows.size
          ws.rows.last.cells[5].escape_formulas = false
          ws.rows.last.cells[5].value = "=D#{r}-E#{r}"
          ws.rows.last.cells[5].formula_value = (tin - tout).to_s("F")
          ws.rows.last.cells[5].style = @s[:tmoney]
          ws.auto_filter = "A#{first - 1}:F#{ws.rows.size - 1}"
        else
          add ws, [ "Sin movimientos en #{label.downcase}." ], style: @s[:note]
        end
        ws.column_widths 13, 30, 48, 15, 15, 17
        ws.sheet_view.pane { |p| p.top_left_cell = "A#{first}"; p.state = :frozen; p.y_split = first - 1 }
      end
    end

    # 4) Ventas por día --------------------------------------------------------
    def ventas_por_dia(wb)
      wb.add_worksheet(name: "Ventas por día") do |ws|
        width = 8
        header_block(ws, "Ventas por día y forma de pago", period_text, width)
        add ws, [ "Fecha", "Pedidos", "Efectivo", "Tarjeta", "Dólares (en pesos)", "Dólares recibidos (billete)", "Otros", "Total del día" ],
                   style: @s[:head], height: 30
        first = ws.rows.size + 1
        sums = Hash.new(0.to_d)
        entries.select { |e| e.kind == :venta }.each do |e|
          r = ws.rows.size + 1
          a = e.amounts
          add ws, [ e.date, e.orders, a[:efectivo], a[:tarjeta], a[:dolares], e.usd, a[:otros], f("=C#{r}+D#{r}+E#{r}+G#{r}") ],
                     style: [ @s[:date], @s[:int], @s[:money], @s[:money], @s[:money], @s[:usd], @s[:money], @s[:in] ],
                     types: [ :date ] + [ nil ] * 7,
                     formula_values: [ nil ] * 7 + [ e.total.to_s("F") ]
          sums[1] += e.orders
          sums[2] += a[:efectivo]
          sums[3] += a[:tarjeta]
          sums[4] += a[:dolares]
          sums[5] += e.usd
          sums[6] += a[:otros]
          sums[7] += e.total
        end
        totals_row(ws, first, ws.rows.size, (1..7).to_a, width: width, values: sums,
                   styles_for: { 1 => @s[:tint], 5 => @s[:tusd] })
        ws.auto_filter = "A#{first - 1}:H#{ws.rows.size - 1}"
        ws.column_widths 13, 10, 15, 15, 17, 17, 14, 16
        ws.sheet_view.pane { |p| p.top_left_cell = "A#{first}"; p.state = :frozen; p.y_split = first - 1 }
      end
    end

    # 5) Todos los movimientos -------------------------------------------------
    def todos(wb)
      wb.add_worksheet(name: "Todos los movimientos") do |ws|
        width = 10
        header_block(ws, "Todos los movimientos", "#{period_text} · los egresos van en negativo", width)
        add ws, [ "Fecha", "Tipo", "Concepto", "Detalle", "Forma de pago", "Efectivo", "Tarjeta", "Dólares (en pesos)", "Otros", "Total" ],
                   style: @s[:head], height: 30
        first = ws.rows.size + 1
        sums = Hash.new(0.to_d)
        entries.each do |e|
          sign = e.ingreso? ? 1 : -1
          a = BUCKETS.keys.map { |k| e.amounts[k].zero? ? 0.to_d : e.amounts[k] * sign }
          r = ws.rows.size + 1
          add ws, [ e.date, e.ingreso? ? "Ingreso" : "Egreso", KIND_LABELS[e.kind], [ e.concept, e.detail ].compact_blank.join(" · "),
                       e.methods_label ] + a + [ f("=SUM(F#{r}:I#{r})") ],
                     style: [ @s[:date], @s[:text], @s[:text], @s[:text], @s[:text] ] + [ @s[:money] ] * 4 + [ e.ingreso? ? @s[:in] : @s[:out] ],
                     types: [ :date, :string, :string, :string, :string ] + [ nil ] * 5,
                     formula_values: [ nil ] * 9 + [ (e.total * sign).to_s("F") ]
          a.each_with_index { |v, i| sums[5 + i] += v }
          sums[9] += e.total * sign
        end
        totals_row(ws, first, ws.rows.size, (5..9).to_a, label: "Neto", width: width, values: sums)
        ws.auto_filter = "A#{first - 1}:J#{ws.rows.size - 1}"
        ws.column_widths 13, 10, 26, 50, 18, 14, 14, 16, 13, 15
        ws.sheet_view.pane { |p| p.top_left_cell = "A#{first}"; p.state = :frozen; p.y_split = first - 1 }
      end
    end
  end
end
