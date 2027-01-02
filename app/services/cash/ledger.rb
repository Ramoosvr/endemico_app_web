module Cash
  # Every movement of cash (pesos) since the first corte, with the balance
  # after each one: in the drawer (caja), in the weekly envelopes (sobres) and
  # in total — what there should be right now.
  #
  # - Ventas en efectivo: + caja (each order's cash part, also from "dividido").
  # - Ventas en dólares: the change is given in pesos: − caja.
  # - Devoluciones of cash sales: − caja.
  # - Pagos a proveedores: "efectivo" − caja, "sobres" − sobres.
  #   With dollars, only the change the supplier gives back in pesos: + caja.
  # - Devoluciones de proveedores: "efectivo" + caja, "sobres" + sobres.
  # - Retiros: from caja or from sobres (bank deposit, etc.).
  # - Entradas: cash put into the drawer that isn't a sale: + caja; when it
  #   comes from the sobres, − sobres too (externo is new money).
  # - Corte (cierre): the counted cash replaces the drawer balance; any gap
  #   shows as "Diferencia al contar". Then the sobre moves caja → sobres.
  # - Entrada (apertura): also replaces the balance, only since they are checked
  #   against the drawer (Cash::Drawer uses the same rules).
  # Dollars are not pesos: they are only totaled apart.
  class Ledger
    Row = Struct.new(:at, :kind, :label, :detail, :caja, :sobres, :caja_after, :sobres_after, :count, keyword_init: true) do
      def amount = caja.to_d + sobres.to_d
      def total_after = caja_after + sobres_after
    end

    attr_reader :rows, :caja, :sobres, :started_at, :usd

    def initialize(now: Time.current)
      @now = now
    end

    def call
      first = CashCount.cierres.where.not(cash_sobre: nil).order(:created_at).first
      @rows = []
      @caja = @sobres = 0.to_d
      @usd = 0.to_d
      return self unless first

      @started_at = first.created_at
      events(first).sort_by { |e| [ e[:at], e[:order] ] }.each { |e| apply(e) }
      self
    end

    def total = caja + sobres

    private

    def events(first)
      from = first.created_at
      list = []

      CashCount.cierres.where(created_at: from..@now).where.not(cash_sobre: nil).includes(:user).find_each do |c|
        list << { at: c.created_at, order: 2, type: :cierre, record: c }
      end

      CashCount.aperturas.where(created_at: from..@now).where.not(cash_expected: nil).includes(:user).find_each do |c|
        list << { at: c.created_at, order: 2, type: :apertura, record: c }
      end

      Order.where(status: %w[completed refunded]).where(completed_at: from..@now).find_each do |o|
        cash = o.drawer_cash
        @usd += o.usd_amount.to_d if o.status == "completed"
        if o.drawer_usd_change.positive?
          list << { at: o.completed_at, order: 1, type: :cambio, amount: -o.drawer_usd_change, record: o }
          if o.status == "refunded" && o.refunded_at && o.refunded_at <= @now
            list << { at: o.refunded_at, order: 1, type: :cambio, amount: o.drawer_usd_change, record: o }
          end
        end
        next unless cash.positive?
        list << { at: o.completed_at, order: 1, type: :venta, amount: cash, record: o }
        if o.status == "refunded" && o.refunded_at && o.refunded_at <= @now
          list << { at: o.refunded_at, order: 1, type: :devolucion, amount: cash, record: o }
        end
      end

      SupplierPayment.live.where(created_at: from..@now, paid_with: %w[efectivo sobres]).includes(:user).find_each do |p|
        list << { at: p.created_at, order: 1, type: (p.paid_with == "sobres" ? :pago_sobres : :pago_caja), amount: p.amount.to_d, record: p }
      end

      SupplierPayment.live.where(created_at: from..@now, paid_with: SupplierPayment::USD_WITH).find_each do |p|
        @usd -= p.usd_paid.to_d
        next unless p.usd_change.positive?
        list << { at: p.created_at, order: 1, type: :cambio_proveedor, amount: p.usd_change, record: p }
      end

      SupplierRefund.live.where(created_at: from..@now, returned_to: %w[efectivo sobres]).includes(:supplier_payment).find_each do |r|
        list << { at: r.created_at, order: 1, type: (r.returned_to == "sobres" ? :reembolso_sobres : :reembolso_caja), amount: r.amount.to_d, record: r }
      end

      CashWithdrawal.valid.where(created_at: from..@now).includes(:user).find_each do |w|
        list << { at: w.created_at, order: 1, type: (w.source == "sobres" ? :retiro_sobres : :retiro_caja), amount: w.amount.to_d, record: w }
      end

      CashDeposit.valid.where(created_at: from..@now).includes(:user).find_each do |d|
        list << { at: d.created_at, order: 1, type: (d.source == "sobres" ? :entrada_sobres : :entrada), amount: d.amount.to_d, record: d }
      end
      list
    end

    def apply(e)
      r = e[:record]
      case e[:type]
      when :venta
        # Consecutive cash sales collapse into one row.
        last = @rows.last
        if last&.kind == :venta
          last.caja += e[:amount]
          last.count += 1
          last.detail = "#{last.count} pedidos · hasta #{e[:at].in_time_zone.strftime('%H:%M')}"
          @caja += e[:amount]
          last.caja_after = @caja
        else
          push(e[:at], :venta, "Ventas en efectivo", "pedido ##{r.id}", caja: e[:amount], count: 1)
        end
      when :cambio
        push(e[:at], :cambio, "Cambio en pesos de venta en dólares", "pedido ##{r.id}", caja: e[:amount])
      when :devolucion
        push(e[:at], :devolucion, "Devolución", "pedido ##{r.id}#{r.refund_reason.present? ? " · #{r.refund_reason}" : ''}", caja: -e[:amount])
      when :pago_caja
        push(e[:at], :pago, "Pago a proveedor (de caja)", [ r.supplier, r.description ].compact_blank.join(" · "), caja: -e[:amount])
      when :cambio_proveedor
        push(e[:at], :entrada, "Cambio en pesos de pago en dólares", [ r.supplier, r.usd_label ].compact_blank.join(" · "), caja: e[:amount])
      when :pago_sobres
        push(e[:at], :pago, "Pago a proveedor (de sobres)", [ r.supplier, r.description ].compact_blank.join(" · "), sobres: -e[:amount])
      when :reembolso_caja
        push(e[:at], :entrada, "Devolución de proveedor (a caja)", [ r.supplier, r.reason ].compact_blank.join(" · "), caja: e[:amount])
      when :reembolso_sobres
        push(e[:at], :entrada, "Devolución de proveedor (a sobres)", [ r.supplier, r.reason ].compact_blank.join(" · "), sobres: e[:amount])
      when :retiro_caja
        push(e[:at], :retiro, "Retiro de caja", r.reason.to_s, caja: -e[:amount])
      when :entrada
        push(e[:at], :entrada, "Efectivo agregado a caja (externo)", [ r.reason, r.user&.name ].compact_blank.join(" · "), caja: e[:amount])
      when :entrada_sobres
        push(e[:at], :entrada, "De los sobres a caja", [ r.reason, r.user&.name ].compact_blank.join(" · "),
             caja: e[:amount], sobres: -e[:amount])
      when :retiro_sobres
        push(e[:at], :retiro, "Sacado de los sobres", r.reason.to_s, sobres: -e[:amount])
      when :apertura
        count_drawer(r, r.total.to_d, "entrada #{r.shift == "tarde" ? "tarde" : "mañana"} · #{r.user&.name}")
      when :cierre
        who = "corte #{r.shift == "tarde" ? "tarde" : "mañana"} · #{r.user&.name}"
        count_drawer(r, r.sold_cash.to_d, who)
        sobre = r.cash_sobre.to_d
        push(r.created_at, :sobre, "Pasa al sobre", "#{who} · en caja se quedan #{money(@caja - sobre)}",
             caja: -sobre, sobres: sobre)
      end
    end

    def count_drawer(corte, counted, who)
      gap = counted - @caja
      # The very first corte only sets the starting point.
      if @rows.empty?
        push(corte.created_at, :inicio, "Punto de partida (primer corte)", "#{who} · contado en caja", caja: counted)
      elsif gap.nonzero?
        push(corte.created_at, :diferencia, gap.positive? ? "Sobró al contar en el corte" : "Faltó al contar en el corte",
             "#{who} · contado #{money(counted)}, el sistema esperaba #{money(@caja)}", caja: gap)
      end
    end

    def push(at, kind, label, detail, caja: 0, sobres: 0, count: nil)
      @caja += caja.to_d
      @sobres += sobres.to_d
      @rows << Row.new(at: at, kind: kind, label: label, detail: detail, caja: caja.to_d, sobres: sobres.to_d,
                       caja_after: @caja, sobres_after: @sobres, count: count)
    end

    def money(v) = ActiveSupport::NumberHelper.number_to_currency(v, unit: "$", precision: 2)
  end
end
