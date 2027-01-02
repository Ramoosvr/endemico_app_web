# Los sobres de una semana (lunes a domingo): lo que se guardó en los sobres
# de cada cierre, menos todo lo que salió de ellos (pagos a proveedores,
# retiros y lo que se pasó a la caja), más lo que regresó.
# Desde el 23 dic cada salida dice de qué sobre fue (EnvelopeDraw) y cuenta en
# la semana de ese sobre; las de antes, en la semana que se les asignó.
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

  # Una salida de los sobres (o un regreso, con cantidad negativa). `code` es
  # nil en las de antes, cuando no se anotaba el sobre.
  # `usd`: dólares que salieron del sobre, aparte de los pesos.
  Out = Struct.new(:record, :amount, :code, :usd) do
    def at = record.created_at
  end

  def outs
    @outs ||= (coded_outs + old_outs).sort_by(&:at)
  end

  def payments_total = total_of(SupplierPayment)
  def withdrawals_total = total_of(CashWithdrawal) + total_of(CashDeposit)
  def refunds_total = -total_of(SupplierRefund)
  def sobres_total = @sobres_total ||= cierres.sum(:cash_sobre).to_d
  def available = sobres_total - outs.sum { |o| o.amount.to_d }

  # Ventas de la semana (lo que va hasta ahorita), por método de pago.
  def sales
    @sales ||= begin
      orders = Order.completed.where(completed_at: range).to_a
      by = Hash.new(0.to_d)
      orders.each { |o| o.amounts_by_method.each { |k, v| by[k] += v } }
      { total: orders.sum(&:total).to_d, count: orders.size, by_method: by.reject { |_, v| v.zero? } }
    end
  end

  # Propinas anotadas en los cierres de la semana.
  def tips
    { card: cierres.sum(:tip_card).to_d, cash: cierres.sum(:tip_cash).to_d }
  end

  def label
    "#{start.strftime('%d/%m')} – #{finish.strftime('%d/%m')}"
  end

  private

  def total_of(model) = outs.select { |o| o.record.is_a?(model) }.sum(0.to_d) { |o| o.amount.to_d }

  def coded_outs
    EnvelopeDraw.live.where(cash_count_id: cierres.map(&:id)).includes(:cash_count, drawable: :user)
                .map { |d| Out.new(d.drawable, d.amount, d.code, d.usd_amount) }
  end

  def old_outs
    [ [ SupplierPayment.live.where(envelope_week: start), 1 ],
      [ SupplierRefund.live.where(returned_to: "sobres", envelope_week: start), -1 ],
      [ CashWithdrawal.valid.where(source: "sobres", created_at: range), 1 ],
      [ CashDeposit.valid.where(source: "sobres", created_at: range), 1 ] ].flat_map do |scope, sign|
      scope.where.missing(:envelope_draws).includes(:user).map { |r| Out.new(r, r.amount.to_d * sign, nil) }
    end
  end
end
