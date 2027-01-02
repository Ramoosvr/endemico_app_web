module Cash
  # Lo que debe haber en la caja en este momento, contado desde el corte
  # anterior (Diego 23 dic: por corte, nunca por hora):
  #
  #   lo que se quedó en el corte anterior
  #   + ventas en efectivo − cambio en pesos de las ventas en dólares
  #   − devoluciones − pagos a proveedores con efectivo de caja − retiros
  #   + efectivo agregado + lo que un proveedor regresó a la caja
  #   + cambio en pesos de los pagos a proveedores con dólares
  #
  # La caja se cuenta igual en la entrada y en el cierre. La tarjeta y el
  # efectivo vendido se cuentan desde el último cierre.
  class Drawer
    Line = Struct.new(:label, :amount)

    attr_reader :now, :lines, :cash, :usd, :card, :cash_sales, :usd_sales, :other_sales

    def initialize(now: Time.current)
      @now = now
      count_cash
      count_sales
    end

    # Último corte que dejó la caja contada. Las entradas de antes de esta regla
    # no se compararon con nada, así que no sirven de punto de partida.
    def base
      return @base if defined?(@base)
      scope = CashCount.live.where(created_at: ..now)
      @base = scope.cierres.where.not(cash_sobre: nil).or(scope.where.not(cash_expected: nil)).order(:created_at, :id).last
    end

    def last_cierre
      return @last_cierre if defined?(@last_cierre)
      @last_cierre = CashCount.cierres.where(created_at: ..now).order(:created_at, :id).last
    end

    # Sin un corte anterior no hay contra qué comparar.
    def known? = base.present?
    def sales_from = last_cierre&.created_at

    private

    def count_cash
      @lines = []
      @cash = @usd = 0.to_d
      return unless known?

      window = base.created_at..now
      @usd = base.usd_left
      add("Se quedó en caja en el corte #{base.code} (#{base.created_at.in_time_zone.strftime('%d/%m %H:%M')})", base.cash_left)

      sold = after(Order.where(status: %w[completed refunded]), :completed_at, window)
      back = after(Order.where(status: "refunded"), :refunded_at, window)
      add("Ventas en efectivo", sold.sum(&:drawer_cash))
      add("Cambio en pesos de ventas en dólares", -sold.sum(&:drawer_usd_change))
      add("Devoluciones a clientes", -back.sum { |o| o.drawer_cash - o.drawer_usd_change })
      @usd += sold.sum(&:usd_amount) - back.sum(&:usd_amount)

      add("Pagos a proveedores con efectivo de caja", -after(SupplierPayment.live.where(paid_with: "efectivo"), :created_at, window).sum { |p| p.amount.to_d })
      usd_payments = after(SupplierPayment.live.where(paid_with: SupplierPayment::USD_WITH), :created_at, window)
      add("Cambio en pesos de pagos a proveedores con dólares", usd_payments.sum(&:usd_change))
      @usd -= usd_payments.reject(&:usd_from_envelopes?).sum { |p| p.usd_paid.to_d }
      add("Devoluciones de proveedores", after(SupplierRefund.live.where(returned_to: "efectivo"), :created_at, window).sum { |r| r.amount.to_d })
      add("Retiros de caja", -after(CashWithdrawal.valid.from_caja, :created_at, window).sum { |w| w.amount.to_d })
      add("Efectivo agregado a caja", after(CashDeposit.valid, :created_at, window).sum { |d| d.amount.to_d })
      @cash = lines.sum(0.to_d, &:amount)
    end

    def count_sales
      from = sales_from || now.beginning_of_day
      totals = Hash.new(0.to_d)
      after(Order.completed, :completed_at, from..now).each { |o| o.amounts_by_method.each { |k, v| totals[k] += v } }
      @card = totals["tarjeta"]
      @cash_sales = totals["efectivo"]
      @usd_sales = totals["dolares"]
      @other_sales = totals.except("tarjeta", "efectivo", "dolares")
    end

    # Lo del instante exacto del corte anterior ya quedó en ese corte.
    def after(scope, column, window)
      scope.where(column => window).where.not(column => window.begin).to_a
    end

    def add(label, amount)
      lines << Line.new(label, amount.to_d.round(2)) if lines.empty? || amount.to_d.nonzero?
    end
  end
end
