# Los sobres de una semana (lunes a domingo): lo que se guardó en los sobres
# de cada cierre, menos los pagos a proveedores en efectivo cargados a esa
# semana.
class EnvelopeWeek
  attr_reader :start

  def self.for(date)
    new(date.to_date.beginning_of_week(:monday))
  end

  def self.current
    self.for(Date.current)
  end

  def initialize(start)
    @start = start
  end

  def finish = start + 6
  def previous = self.class.new(start - 7)
  def next_week = self.class.new(start + 7)
  def current? = start == self.class.current.start

  def range
    start.in_time_zone.beginning_of_day..finish.in_time_zone.end_of_day
  end

  def cierres
    CashCount.cierres.where(created_at: range).where.not(cash_sobre: nil).includes(:user).order(:created_at)
  end

  def payments
    SupplierPayment.live.where(envelope_week: start).includes(:user).order(:created_at)
  end

  # Lo que los proveedores regresaron a los sobres de esta semana.
  def refunds
    SupplierRefund.live.where(returned_to: "sobres", envelope_week: start).includes(:user, :supplier_payment).order(:created_at)
  end

  def sobres_total = cierres.sum(:cash_sobre).to_d
  def payments_total = payments.sum(:amount).to_d
  def refunds_total = refunds.sum(:amount).to_d
  def available = sobres_total - payments_total + refunds_total

  # Ventas de la semana (lo que va hasta ahorita), por método de pago.
  def sales
    @sales ||= begin
      orders = Order.completed.where(completed_at: range).to_a
      by = Hash.new(0.to_d)
      orders.each { |o| o.amounts_by_method.each { |k, v| by[k] += v } }
      { total: orders.sum(&:total).to_d, count: orders.size, by_method: by.reject { |_, v| v.zero? } }
    end
  end

  def label
    "#{start.strftime('%d/%m')} – #{finish.strftime('%d/%m')}"
  end
end
