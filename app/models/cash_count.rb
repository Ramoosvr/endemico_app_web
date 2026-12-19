class CashCount < ApplicationRecord
  KINDS = %w[apertura cierre].freeze
  SHIFTS = %w[manana tarde].freeze
  SHIFT_LABELS = { "manana" => "Mañana (6:00 – 14:00)", "tarde" => "Tarde (14:00 – 21:00)" }.freeze
  DENOMINATIONS = [ 1, 2, 5, 10, 20, 50, 100, 200, 500 ].freeze
  USD_DENOMINATIONS = [ 1, 5, 10, 20, 50, 100 ].freeze
  # Efectivo que se queda en caja al cierre; el resto de la venta va al sobre.
  FONDO = 1500.to_d
  # Piezas que se cuentan a mano en cada cierre (códigos de Matriz).
  # POS-211 = Agua de coco embotellada (no "Agua de coco orgánica", ALI-36).
  # Pies: POS-03 Plátano, POS-05 Guayaba, POS-09 Queso (POS-05 antes era el
  # "PAN DULCE" archivado; Matriz reusó el código para el Pie Guayaba).
  # EMB-06 = Topo Chico (producto "Topo chico" y Refresher; antes AGU-04); EMB-02 = San Pellegrino.
  STOCK_COUNT_CODES = %w[POS-04 POS-02 POS-03 POS-05 POS-09 EMB-03 EMB-04 EMB-05 POS-211 EMB-01 EMB-06 EMB-02].freeze
  # Nota de los ajustes que deja un corte con diferencia en el stock.
  STOCK_ADJUST_NOTE = "Conteo de stock en corte".freeze

  belongs_to :user

  validates :kind,  inclusion: { in: KINDS }
  validates :shift, inclusion: { in: SHIFTS }, allow_nil: true
  DENOMINATIONS.each do |d|
    validates :"d#{d}", numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  end
  USD_DENOMINATIONS.each do |d|
    validates :"usd#{d}", numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  end

  # Why the sobre doesn't match (e.g. "se dejó más en caja para un pago a
  # proveedor"). Required when it doesn't; saved at the top of the notes.
  attr_accessor :sobre_reason
  # Por qué no cuadra el conteo de stock. Obligatorio si hay diferencia;
  # queda al inicio de las notas y en el ajuste de cada pieza.
  attr_accessor :stock_reason

  validate :reparto_cuadra, if: -> { kind == "cierre" }
  before_save :prepend_sobre_reason
  before_save :prepend_stock_reason
  validate :stock_cuadra
  after_create :adjust_stock_to_count
  # Reporte diario de ventas y utilidad al cerrar el turno de la tarde.
  after_create_commit -> { SalesReport::Sender.after_cierre(self) }

  # Ingredients to count, in STOCK_COUNT_CODES order (skips missing ones).
  def self.stock_count_items
    by_code = Ingredient.active.where(external_id: STOCK_COUNT_CODES).index_by(&:external_id)
    STOCK_COUNT_CODES.filter_map { |c| by_code[c] }
  end

  # Form input: { "POS-05" => "9", ... }
  attr_reader :counted_stock

  def counted_stock=(hash)
    @counted_stock = hash.to_h.transform_keys(&:to_s)
  end

  def stock_mismatches
    Array(stock_counts).reject { |r| r["counted"].to_d == r["system"].to_d }
  end

  # Se guardó con diferencia en el sobre o en el stock.
  def cuadra?
    cash_difference.to_d.zero? && stock_mismatches.empty?
  end

  before_save :recalc_total
  before_create :assign_code

  # Unambiguous characters only (no 0/O, 1/I/L, 2/Z, 5/S, 8/B), so the code
  # written by hand on the envelope reads back the same.
  CODE_ALPHABET = "ACDEFHJKMNPRTUVWXY34679".chars.freeze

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

  # Whole day split at 14:00 (same rule as current_shift), so a payment
  # made at 21:30 still belongs to the tarde shift.
  def self.payments_range(date, shift)
    day = date.in_time_zone.all_day
    split = Time.zone.parse("#{date} 14:00")
    shift == "manana" ? (day.begin...split) : (split..day.end)
  end

  # Pagos a proveedores con efectivo de caja durante el turno (los pagados
  # con dinero semanal salen de los sobres, no de aquí), menos lo que los
  # proveedores regresaron a la caja en el turno.
  def self.supplier_cash_in_shift(date, shift)
    range = payments_range(date, shift)
    paid = SupplierPayment.live.where(paid_with: "efectivo", created_at: range).sum(:amount).to_d
    paid - SupplierRefund.live.where(returned_to: "efectivo", created_at: range).sum(:amount).to_d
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

  # "0312-T-K7XM": day+month, shift, 4 random characters.
  def assign_code
    time = (created_at || Time.current).in_time_zone
    prefix = "#{time.strftime('%d%m')}-#{(shift.presence || self.class.current_shift) == 'manana' ? 'M' : 'T'}-"
    20.times do
      self.code = prefix + Array.new(4) { CODE_ALPHABET.sample }.join
      return unless self.class.exists?(code: code)
    end
    self.code = prefix + SecureRandom.alphanumeric(6).upcase
  end

  # Every listed piece is counted; the system stock is read at save time.
  # A difference is allowed only with a note that explains it.
  def stock_cuadra
    return unless new_record?
    counted = counted_stock || {}
    rows = []
    missing = []
    self.class.stock_count_items.each do |ing|
      raw = counted[ing.external_id].to_s.strip
      if raw !~ /\A\d+\z/
        missing << ing.name
        next
      end
      rows << { "code" => ing.external_id, "name" => ing.name, "system" => ing.stock.to_d.round(3).to_s, "counted" => raw }
    end
    if missing.any?
      errors.add(:base, "Falta contar: #{missing.join(', ')}")
      return
    end
    self.stock_counts = rows
    diffs = stock_mismatches
    if diffs.any? && stock_reason.to_s.strip.length < 5
      errors.add(:base, "El stock no cuadra: #{stock_diff_detail}. Vuelve a contar, o escribe por qué no cuadra y guarda así")
    end
  end

  # Lo contado manda: si no cuadró (y se explicó en Notas), el stock queda
  # en lo contado con un "ajuste" por la diferencia, así el siguiente turno
  # arranca del número real y la diferencia no se arrastra turno tras turno.
  # Corre dentro de la misma transacción del corte.
  def adjust_stock_to_count
    stock_mismatches.each do |r|
      ing = Ingredient.find_by(external_id: r["code"])
      next unless ing
      delta = r["counted"].to_d - ing.stock.to_d
      next if delta.zero?
      ing.apply_movement!(delta, kind: "ajuste", user: user,
                          note: "#{STOCK_ADJUST_NOTE} #{code} (#{kind_label.downcase}): sistema #{r['system'].to_d.to_i}, contado #{r['counted']}. Motivo: #{stock_reason.to_s.strip.truncate(150)}")
    end
  end

  # Venta total en efectivo (lo que hay contado en caja, que ya trae
  # descontado lo pagado hoy a proveedores) = fondo + sobre. Los pagos a
  # proveedores con efectivo de caja se guardan solo como dato informativo.
  # Si no cuadra, se guarda igual con la diferencia, explicada en Notas.
  def reparto_cuadra
    venta = sold_cash.to_d
    if venta.negative?
      errors.add(:base, "La venta en efectivo no puede ser negativa")
      return
    end
    if new_record?
      self.cash_supplier_payments = self.class.supplier_cash_in_shift(Time.zone.today, shift.presence || self.class.current_shift)
    end
    self.cash_fondo = self.class.fondo_for(venta)
    esperado = venta - cash_fondo

    if cash_sobre.nil?
      errors.add(:base, "Falta lo que va en el sobre (debe ser $#{format('%.2f', esperado)})")
      return
    end

    diff = cash_sobre.to_d - esperado
    self.cash_difference = diff.zero? ? nil : diff
    if diff.nonzero? && sobre_reason.to_s.strip.length < 5
      que = diff.positive? ? "Sobran" : "Faltan"
      errors.add(:base, "No cuadra: #{que} $#{format('%.2f', diff.abs)} en el sobre (venta $#{format('%.2f', venta)} − fondo $#{format('%.2f', cash_fondo)} = $#{format('%.2f', esperado)}). Vuelve a contar, o escribe por qué no cuadra y guarda así")
    end
  end

  def prepend_sobre_reason
    reason = sobre_reason.to_s.strip
    return if reason.empty? || cash_difference.to_d.zero?
    que = cash_difference.positive? ? "sobran" : "faltan"
    line = "Sobre no cuadra (#{que} $#{format('%.2f', cash_difference.abs)}): #{reason}"
    self.notes = [ line, notes.to_s.strip.presence ].compact.join(" · ")
  end

  def stock_diff_detail
    stock_mismatches.map do |r|
      delta = r["counted"].to_d - r["system"].to_d
      "#{r['name']} #{delta.positive? ? 'sobran' : 'faltan'} #{delta.abs.to_i} (sistema #{r['system'].to_d.to_i}, contado #{r['counted']})"
    end.join(", ")
  end

  def prepend_stock_reason
    reason = stock_reason.to_s.strip
    return if reason.empty? || stock_mismatches.empty?
    line = "Stock no cuadra (#{stock_diff_detail}): #{reason}"
    self.notes = [ line, notes.to_s.strip.presence ].compact.join(" · ")
  end
end
