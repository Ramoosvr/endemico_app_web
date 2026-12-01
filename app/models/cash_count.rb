class CashCount < ApplicationRecord
  KINDS = %w[apertura cierre].freeze
  SHIFTS = %w[manana tarde].freeze
  SHIFT_LABELS = { "manana" => "Mañana (6:00 – 14:00)", "tarde" => "Tarde (14:00 – 21:00)" }.freeze
  DENOMINATIONS = [ 1, 2, 5, 10, 20, 50, 100, 200, 500 ].freeze
  USD_DENOMINATIONS = [ 1, 5, 10, 20, 50, 100 ].freeze
  # Efectivo que se queda en caja al cierre; el resto de la venta va al sobre.
  FONDO = 1500.to_d

  belongs_to :user

  validates :kind,  inclusion: { in: KINDS }
  validates :shift, inclusion: { in: SHIFTS }, allow_nil: true
  DENOMINATIONS.each do |d|
    validates :"d#{d}", numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  end
  USD_DENOMINATIONS.each do |d|
    validates :"usd#{d}", numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  end

  validate :reparto_cuadra, if: -> { kind == "cierre" }

  before_save :recalc_total

  scope :aperturas, -> { where(kind: "apertura") }
  scope :cierres,   -> { where(kind: "cierre") }
  scope :recent,    -> { order(created_at: :desc) }

  def recalc_total
    self.total = DENOMINATIONS.sum { |d| public_send("d#{d}").to_i * d }
    self.total_usd = USD_DENOMINATIONS.sum { |d| public_send("usd#{d}").to_i * d }
  end

  # Fondo que corresponde a una venta: 1,500, o toda la venta si no alcanza.
  def self.fondo_for(venta)
    [ FONDO, venta.to_d ].min.clamp(0, FONDO)
  end

  def kind_label
    kind == "apertura" ? "Entrada" : "Salida"
  end

  def shift_label
    SHIFT_LABELS[shift] || "—"
  end

  # Rango del turno dado una fecha
  def self.shift_range(date, shift)
    case shift
    when "manana" then Time.zone.parse("#{date} 06:00")..Time.zone.parse("#{date} 14:00")
    when "tarde"  then Time.zone.parse("#{date} 14:00")..Time.zone.parse("#{date} 21:00")
    end
  end

  def self.current_shift
    hour = Time.current.hour
    hour < 14 ? "manana" : "tarde"
  end

  # Ventas registradas por el sistema en el turno
  def self.sales_in_shift(date, shift)
    range = shift_range(date, shift)
    return {} unless range

    orders = Order.completed.where(completed_at: range)
    totals = Order::PAYMENT_METHODS.to_h { |m| [ m, 0.to_d ] }
    orders.each do |o|
      o.amounts_by_method.each do |key, amount|
        totals[key] += amount if totals.key?(key)
      end
    end
    # Views read @sales[:efectivo]; keys are strings, so allow both.
    totals.merge("total" => orders.sum(&:total)).with_indifferent_access
  end

  private

  # Venta total en efectivo = fondo + sobre.
  def reparto_cuadra
    venta = sold_cash.to_d
    if venta.negative?
      errors.add(:base, "La venta en efectivo no puede ser negativa")
      return
    end
    self.cash_fondo = self.class.fondo_for(venta)
    esperado = venta - cash_fondo

    if cash_sobre.nil?
      errors.add(:base, "Falta lo que va en el sobre (debe ser $#{format('%.2f', esperado)})")
    elsif cash_sobre.to_d != esperado
      errors.add(:base, "No cuadra: venta $#{format('%.2f', venta)} − fondo $#{format('%.2f', cash_fondo)} = $#{format('%.2f', esperado)} en el sobre, pero pusiste $#{format('%.2f', cash_sobre)}")
    end
  end
end
