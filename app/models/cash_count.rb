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
  # Nota de los ajustes autorizados cuando el corte no cuadra.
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

  # Por qué no cuadra el stock: solo viaja a la autorización (StockCountAttempt).
  attr_accessor :stock_reason
  # Por qué no cuadra el dinero: solo viaja a la autorización (MoneyCountAttempt).
  attr_accessor :money_reason

  # Diferencia que no cuenta: los centavos no se pueden contar en monedas.
  CENTS = 1
  # Pesos sueltos de más o de menos que no detienen el corte (quedan anotados).
  def self.tolerance = [ Setting.get("corte_tolerancia").to_d, (CENTS - 0.01).to_d ].max
  # Si dos personas (o dos toques) guardan el mismo corte, solo queda uno.
  DUPLICATE_WINDOW = 30.minutes

  belongs_to :annulled_by_user, class_name: "User", optional: true
  has_many :envelope_draws, dependent: :restrict_with_error

  before_validation :read_drawer, on: :create
  validate :not_saved_twice, on: :create
  # Antes del dinero: primero se cobran las cuentas y luego se cuenta.
  validate :tabs_are_paid, on: :create
  validate :money_cuadra, on: :create
  validate :stock_cuadra, on: :create
  validate :tips_written, on: :create, if: -> { kind == "cierre" }
  after_create :use_authorization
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

  # Lee lo contado contra el stock de este momento; regresa lo que falta contar.
  def read_stock_count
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
    self.stock_counts = rows if missing.empty?
    missing
  end

  # Se guardó con diferencia en el dinero o en el stock.
  def cuadra?
    money = checked_against_drawer? ? money_mismatches.empty? : cash_difference.to_d.zero?
    money && stock_mismatches.empty?
  end

  # Cortes de antes de esta regla: no guardaron cuánto debía haber.
  def checked_against_drawer? = !cash_expected.nil?

  def drawer = @drawer ||= Cash::Drawer.new

  # [{ "key", "counted", "system" }] de lo que no coincide: pesos, dólares y tarjeta.
  def money_mismatches
    return [] unless checked_against_drawer?
    [ [ "efectivo", total, cash_expected ], [ "dolares", total_usd, usd_expected ],
      ([ "tarjeta", sold_card, card_expected ] if kind == "cierre") ].compact.filter_map do |key, counted, system|
      delta = (counted.to_d - system.to_d).abs
      next if key == "efectivo" ? delta <= self.class.tolerance : delta < CENTS
      { "key" => key, "counted" => counted.to_d.to_s("F"), "system" => system.to_d.to_s("F") }
    end
  end

  # Propinas del turno: se anotan, pero no son venta ni cuentan en el cuadre.
  def tips? = !tip_card.nil? || !tip_cash.nil?

  # Lo que se quedó en la caja después de este corte.
  def cash_left = kind == "cierre" ? total.to_d - cash_sobre.to_d : total.to_d
  def usd_left = kind == "cierre" ? total_usd.to_d - (usd_sobre || total_usd).to_d : total_usd.to_d

  def annulled? = annulled_at.present?

  # Un corte repetido o mal hecho se anula con su motivo; nunca se borra.
  def annul!(by:, reason:)
    reason = reason.to_s.squish
    errors.add(:base, "Este corte ya estaba anulado") if annulled?
    errors.add(:base, "Escribe por qué se anula (ej. se guardó dos veces)") if reason.blank?
    errors.add(:base, "El motivo es muy largo (máximo 300 letras)") if reason.length > 300
    errors.add(:base, "Ya se sacó dinero de este sobre: primero anula esos pagos") if envelope_draws.live.exists?
    return false if errors.any?
    update_columns(annulled_at: Time.current, annulled_by_user_id: by.id, annul_reason: reason, updated_at: Time.current)
    true
  end

  # ── Sobre ──

  # Lo que queda en el sobre de este corte, según lo que se anotó que salió.
  def envelope_balance = cash_sobre.to_d - envelope_draws.select(&:live?).sum { |d| d.amount.to_d }

  # Los dólares del sobre, aparte de los pesos.
  def envelope_usd_balance = usd_sobre.to_d - envelope_draws.select(&:live?).sum { |d| d.usd_amount.to_d }

  # Sobres de los que se puede sacar dinero. Antes de esta regla no se anotaba
  # de cuál salía, así que esos solo se ofrecen si son de esta semana o la pasada.
  def self.open_envelopes = envelopes_with(:cash_sobre, &:envelope_balance)
  def self.open_usd_envelopes = envelopes_with(:usd_sobre, &:envelope_usd_balance)

  def self.envelopes_with(column, &balance)
    cierres.where(arel_table[column].gt(0)).where("cash_expected IS NOT NULL OR created_at >= ?", EnvelopeWeek.current.previous.range.begin)
           .includes(:envelope_draws).order(created_at: :desc).select { |c| balance.call(c).positive? }
  end

  def envelope_label
    "#{I18n.l(created_at.in_time_zone.to_date, format: '%d/%m')} #{shift == 'manana' ? 'mañana' : 'tarde'}"
  end

  before_save :recalc_total
  before_create :assign_code

  # Unambiguous characters only (no 0/O, 1/I/L, 2/Z, 5/S, 8/B), so the code
  # written by hand on the envelope reads back the same.
  CODE_ALPHABET = "ACDEFHJKMNPRTUVWXY34679".chars.freeze

  # Los anulados se ven en el historial, pero no cuentan.
  scope :live,      -> { where(annulled_at: nil) }
  scope :aperturas, -> { live.where(kind: "apertura") }
  scope :cierres,   -> { live.where(kind: "cierre") }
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

  # Turno que toca cerrar: si hoy no se ha hecho ningún cierre es el de la
  # mañana, aunque ya pasen de las 14:00 (antes esos salían como "tarde").
  def self.next_shift(kind)
    return current_shift unless kind == "cierre" && Time.current.hour < 17
    cierres.where(created_at: Time.current.all_day).exists? ? "tarde" : "manana"
  end

  # Ventas por horario: solo para mostrar los cortes de antes de esta regla.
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

  # Todo sale de los billetes contados: lo que debe haber, el fondo y el sobre
  # los calcula el sistema (antes se escribían a mano y siempre "cuadraban").
  def read_drawer
    recalc_total
    self.created_at ||= drawer.now # lo que se venda desde este instante es del siguiente corte
    if drawer.known?
      self.cash_expected = drawer.cash
      self.usd_expected = drawer.usd
      self.card_expected = drawer.card if kind == "cierre"
      self.cash_lines = drawer.lines.map { |l| { "label" => l.label, "amount" => l.amount.to_s("F") } }
    end
    diff = total - cash_expected.to_d
    self.cash_difference = (diff if checked_against_drawer? && diff.abs >= CENTS)
    return unless kind == "cierre"

    self.counted_from = drawer.sales_from
    self.cash_sales = drawer.cash_sales
    self.sold_usd = drawer.usd_sales
    self.sold_cash = total
    self.cash_fondo = self.class.fondo_for(total)
    self.cash_sobre = total - cash_fondo
    # El cambio se da en pesos: los dólares se van completos al sobre.
    self.usd_sobre = total_usd
    self.cash_supplier_payments = SupplierPayment.live.where(paid_with: "efectivo", created_at: (counted_from || Time.current.beginning_of_day)..).sum(:amount)
  end

  # La autorización de Bedelia que cubre esta diferencia, si la hay.
  def money_authorization
    @money_authorization ||= MoneyCountAttempt.usable(kind, since: drawer.base&.created_at).find { |a| a.covers?(money_mismatches) }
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

  # Diego (23 dic): si una pieza no coincide con el sistema, el corte no se
  # guarda. Una diferencia real la autoriza Bedelia por Slack (StockCountAttempt),
  # y eso corrige el stock; así el conteo vuelve a coincidir y ya deja guardar.
  def stock_cuadra
    return unless new_record?
    missing = read_stock_count
    if missing.any?
      errors.add(:base, "Falta contar: #{missing.join(', ')}")
    elsif stock_mismatches.any?
      errors.add(:base, "No se puede guardar porque el stock no cuadra. #{StockCountAttempt.detail(stock_mismatches)}. Vuelve a contar")
    end
  end

  def tips_written
    { tip_card: "tarjeta", tip_cash: "efectivo" }.each do |field, name|
      value = public_send(field)
      errors.add(:base, "Falta la propina en #{name} (si no hubo, escribe 0)") if value.nil?
      errors.add(:base, "La propina en #{name} no puede ser negativa") if value&.negative?
    end
  end

  def not_saved_twice
    previous = self.class.live.where(kind: kind, created_at: DUPLICATE_WINDOW.ago..).order(:created_at).last or return
    errors.add(:base, "Este corte ya se guardó a las #{previous.created_at.in_time_zone.strftime('%H:%M')} (#{previous.code}). No hay que hacerlo otra vez")
  end

  # Diego (23 dic): en la noche no puede quedar una cuenta abierta, es dinero que
  # no se cobró. En el corte de la mañana sí puede haber clientes en mesa; si el de
  # la mañana ya se hizo hoy, cualquier otro cierre es el de la noche.
  def tabs_are_paid
    return if kind != "cierre"
    return if shift == "manana" && self.class.live.cierres.where(shift: "manana", created_at: Time.zone.now.all_day).none?
    tabs = Order.unpaid_tabs.order(:id).to_a
    return if tabs.empty?
    list = tabs.map { |t| "#{t.customer_name} $#{format('%.2f', t.total)}" }.join(", ")
    errors.add(:base, "No se puede cerrar la noche con cuentas sin cobrar: #{list}. Cóbralas en Pendientes")
  end

  # Diego (23 dic): si el dinero contado no es lo que el sistema sabe que hay,
  # el corte no se guarda. Una diferencia real la autoriza Bedelia por Slack.
  def money_cuadra
    errors.add(:base, "Falta lo que se cobró con tarjeta (si no hubo, escribe 0)") if kind == "cierre" && sold_card.nil?
    return if errors.any? || money_mismatches.empty? || money_authorization
    errors.add(:base, "No se puede guardar porque el dinero no cuadra. #{MoneyCountAttempt.detail(money_mismatches)}. Vuelve a contar")
  end

  def use_authorization
    return if money_mismatches.empty?
    money_authorization&.update!(cash_count: self)
  end
end
