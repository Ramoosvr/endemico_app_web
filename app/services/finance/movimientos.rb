module Finance
  # Todo el dinero que entró y salió del negocio desde el inicio, en pesos.
  #
  # Ingresos:
  # - Ventas: una fila por día, con lo cobrado por método (efectivo, tarjeta,
  #   dólares en su equivalente en pesos, app…). Las cortesías no cobran nada.
  # - Efectivo externo: dinero que se metió a la caja y no es venta.
  # - Devoluciones de proveedores: lo que un proveedor nos regresó.
  # Egresos:
  # - Pagos a proveedores, con cualquier forma de pago.
  # - Retiros: lo que se sacó de la caja o de los sobres (no anulados).
  # - Devoluciones de ventas, el día en que se devolvieron.
  # Lo que solo se mueve de un lado a otro (caja → sobres, sobres → caja) no cuenta.
  class Movimientos
    METHOD_LABELS = {
      "efectivo" => "Efectivo", "tarjeta" => "Tarjeta", "dolares" => "Dólares",
      "transferencia" => "Transferencia", "app" => "App"
    }.freeze

    KINDS = {
      venta: "Ventas", externo: "Efectivo externo", reembolso: "Devolución de proveedor",
      proveedor: "Pago a proveedor", retiro: "Retiro", devolucion: "Devolución"
    }.freeze
    INGRESOS = %i[venta externo reembolso].freeze

    Row = Struct.new(:at, :kind, :label, :detail, :method, :amount, :record, keyword_init: true) do
      def ingreso? = INGRESOS.include?(kind)
      def signed = ingreso? ? amount : -amount
    end

    attr_reader :rows

    def call
      @rows = ventas + externos + reembolsos + proveedores + retiros + devoluciones
      @rows.sort_by! { |r| r.at }.reverse!
      self
    end

    def ingresos = rows.select(&:ingreso?).sum(&:amount)
    def egresos = rows.reject(&:ingreso?).sum(&:amount)
    def neto = ingresos - egresos
    def started_at = rows.last&.at
    def by_kind = rows.group_by(&:kind).transform_values { |rs| rs.sum(&:amount) }

    # Meses del más reciente al más viejo, con sus totales.
    def months
      rows.group_by { |r| r.at.in_time_zone.to_date.beginning_of_month }.map do |month, rs|
        inc = rs.select(&:ingreso?).sum(&:amount)
        egr = rs.reject(&:ingreso?).sum(&:amount)
        { month: month, rows: rs, ingresos: inc, egresos: egr, neto: inc - egr }
      end
    end

    private

    def sold_orders
      @sold_orders ||= Order.where(status: %w[completed refunded]).where.not(completed_at: nil)
                            .select(:id, :status, :total, :payment_method, :payment_splits, :completed_at,
                                    :refunded_at, :refund_reason).to_a
    end

    def ventas
      sold_orders.group_by { |o| o.completed_at.in_time_zone.to_date }.filter_map do |day, orders|
        by_method = Hash.new(0.to_d)
        count = 0
        orders.each do |o|
          paid = o.amounts_by_method.except("cortesía")
          next if paid.values.sum.zero?
          count += 1
          paid.each { |m, v| by_method[m] += v }
        end
        total = by_method.values.sum
        next if total.zero?
        detail = by_method.sort_by { |_, v| -v }.map { |m, v| "#{METHOD_LABELS[m] || m.capitalize} #{money(v)}" }.join(" · ")
        last = orders.map(&:completed_at).max
        Row.new(at: last, kind: :venta, label: "Ventas del día", detail: "#{count} pedidos · #{detail}",
                method: by_method.keys.many? ? "Varios" : METHOD_LABELS[by_method.keys.first], amount: total)
      end
    end

    def devoluciones
      sold_orders.select { |o| o.status == "refunded" && o.refunded_at }.filter_map do |o|
        paid = o.amounts_by_method.except("cortesía")
        amount = paid.values.sum
        next if amount.zero?
        Row.new(at: o.refunded_at, kind: :devolucion, label: "Devolución pedido ##{o.id}",
                detail: o.refund_reason.to_s, method: paid.keys.map { |m| METHOD_LABELS[m] || m }.join(", "),
                amount: amount, record: o)
      end
    end

    def externos
      CashDeposit.valid.where(source: "externo").includes(:user).map do |d|
        Row.new(at: d.created_at, kind: :externo, label: "Efectivo agregado a caja",
                detail: [ d.reason, d.user&.name ].compact_blank.join(" · "), method: "Efectivo",
                amount: d.amount.to_d, record: d)
      end
    end

    def proveedores
      SupplierPayment.live.includes(:user, photo_attachment: :blob).map do |p|
        Row.new(at: p.created_at, kind: :proveedor, label: p.supplier.presence || "Pago a proveedor",
                detail: [ p.description, p.user&.name ].compact_blank.join(" · "),
                method: SupplierPayment::PAID_WITH[p.paid_with]&.split(" (")&.first || "—",
                amount: p.amount.to_d, record: p)
      end
    end

    def reembolsos
      SupplierRefund.live.includes(:user, :supplier_payment).map do |r|
        Row.new(at: r.created_at, kind: :reembolso, label: "Devolución de #{r.supplier.presence || 'proveedor'}",
                detail: [ r.reason, r.user&.name ].compact_blank.join(" · "),
                method: SupplierPayment::PAID_WITH[r.returned_to]&.split(" (")&.first || "—",
                amount: r.amount.to_d, record: r)
      end
    end

    def retiros
      CashWithdrawal.valid.includes(:user).map do |w|
        Row.new(at: w.created_at, kind: :retiro, label: w.source_label,
                detail: [ w.reason, w.user&.name ].compact_blank.join(" · "),
                method: w.source == "sobres" ? "Sobres" : "Efectivo", amount: w.amount.to_d, record: w)
      end
    end

    def money(v) = ActiveSupport::NumberHelper.number_to_currency(v, unit: "$", precision: 2, delimiter: ",")
  end
end
