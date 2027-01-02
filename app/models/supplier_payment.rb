# "Pago a proveedores": what a barista paid a supplier, with an optional
# photo of the ticket. It does not touch stock. Cash can come from two places:
# "sobres" (the week's envelopes, see EnvelopeWeek) or "efectivo" (the drawer,
# subtracted from the shift's cierre).
class SupplierPayment < ApplicationRecord
  MAX_PHOTO = 15.megabytes
  PAID_WITH = {
    "sobres" => "Dinero semanal (sobres)",
    "efectivo" => "Efectivo de caja (ventas de hoy)",
    "dolares" => "Dólares de caja (ventas de hoy)",
    "dolares_sobres" => "Dólares de los sobres",
    "transferencia" => "Transferencia",
    "tarjeta" => "Tarjeta"
  }.freeze
  # Con dólares: `amount` sigue en pesos; `usd_paid` son los billetes que se
  # dieron y `usd_rate` el tipo de cambio de Ajustes, el mismo que al cobrar.
  # El cambio lo da el proveedor en pesos y entra a la caja.
  USD_WITH = %w[dolares dolares_sobres].freeze

  include DrawsFromEnvelopes

  belongs_to :user
  belongs_to :paid_with_changed_by, class_name: "User", optional: true
  belongs_to :annulled_by_user, class_name: "User", optional: true
  has_one_attached :photo
  # Las entradas de "Llegó mercancía" que cubre este pago (bot Paco).
  has_many :entradas, class_name: "InventoryMovement", dependent: :nullify
  # Tickets pagados con este pago: sus otros cargos (envío…) también cuentan.
  has_many :arrival_tickets, dependent: :nullify
  # Lo que el proveedor nos regresó de este pago.
  has_many :refunds, class_name: "SupplierRefund", dependent: :restrict_with_error

  # Mercancía regresada que se descontó en este pago.
  has_many :returns, class_name: "SupplierReturn", dependent: :nullify

  # Corte de un proveedor a consigna: pagó lo vendido, no entregas completas.
  has_one :consignment_cut, dependent: :restrict_with_error

  # Diferencia permitida para decir que cuadra (redondeos).
  TOLERANCE = 1

  validate :required_fields
  validate :photo_is_image
  validate :usd_covers_amount, on: :create, if: :usd?

  before_validation :set_usd_rate, on: :create
  after_create :draw_usd_from_envelopes, if: :usd_from_envelopes?

  before_create :assign_envelope_week

  scope :recent, -> { order(created_at: :desc) }
  # Los anulados no cuentan en caja, sobres, ingresos y egresos ni cuadres.
  scope :live, -> { where(annulled_at: nil) }

  def annulled? = annulled_at.present?

  # Solo admin, con justificación. No se borra: queda tachado en el historial.
  # Sus entradas y tickets de Llegó mercancía vuelven a quedar sin pagar (y
  # aparecen en Deudas); si era de sobres, el dinero regresa a los sobres; si
  # era efectivo de caja, deja de restarse del turno (un corte ya cerrado
  # guarda lo que había cuando se hizo).
  def annul!(by:, reason:)
    reason = reason.to_s.squish
    errors.add(:base, "Este pago ya estaba anulado") if annulled?
    errors.add(:base, "Primero anula sus devoluciones") if refunds.any? { |r| r.persisted? && r.annulled_at.nil? }
    errors.add(:base, "Primero anula el corte más nuevo de #{supplier}") if consignment_cut && !consignment_cut.latest?
    errors.add(:base, "Escribe por qué se anula (ej. se registró dos veces)") if reason.blank?
    errors.add(:base, "El motivo es muy largo (máximo 300 letras)") if reason.length > 300
    return false if errors.any?

    transaction do
      consignment_cut&.release!
      entradas.update_all(supplier_payment_id: nil)
      arrival_tickets.update_all(supplier_payment_id: nil)
      returns.update_all(supplier_payment_id: nil)
      update_columns(annulled_at: Time.current, annulled_by_user_id: by.id, annul_reason: reason,
                     envelope_week: nil, updated_at: Time.current)
      release_envelopes!
    end
    entradas.reset
    arrival_tickets.reset
    returns.reset
    true
  end

  def paid_with_label
    PAID_WITH[paid_with] || "—"
  end

  # ── Dólares ──

  def usd? = USD_WITH.include?(paid_with)
  def usd_from_envelopes? = paid_with == "dolares_sobres"

  def self.current_usd_rate = (Setting.get(:usd_rate) || 18).to_d

  # Cambio en pesos que regresó el proveedor.
  def usd_change
    return 0.to_d unless usd?
    [ (usd_paid.to_d * usd_rate.to_d - amount.to_d).round(2), 0.to_d ].max
  end

  # "US$50.00 a $18.00 · cambio $50.00"
  def usd_label
    return unless usd?
    change = " · cambio $#{format('%.2f', usd_change)}" if usd_change.positive?
    "US$#{format('%.2f', usd_paid.to_d)} a $#{format('%.2f', usd_rate.to_d)}#{change}"
  end

  # Del formulario: { "108" => "50.00" } (id del corte => dólares que salieron)
  def usd_envelope_picks=(hash)
    @usd_envelope_picks = hash.to_h.filter_map { |id, v| [ id.to_i, v.to_s.delete(",").to_d.round(2) ] if v.to_s.delete(",").to_d.nonzero? }.to_h
  end

  def usd_envelope_picks = @usd_envelope_picks || {}

  def paid_with_changed? = paid_with_changed_at.present?

  def previous_paid_with_label
    PAID_WITH[previous_paid_with] || "—"
  end

  # El admin corrige con qué se pagó (transferencia → efectivo, sobres → caja…)
  # y escribe por qué. Si ahora es de sobres, dice de cuáles salió
  # (envelope_picks); si deja de serlo, se regresa a los sobres. El efectivo de caja cuenta
  # en Efectivo e Ingresos y egresos al momento; un corte ya cerrado guarda lo
  # que había cuando se hizo.
  def change_paid_with!(to:, reason:, by:, usd_paid: nil)
    to = to.to_s
    reason = reason.to_s.squish
    errors.add(:base, "Este pago está anulado") if annulled?
    errors.add(:base, "Elige con qué se pagó") unless PAID_WITH.key?(to)
    errors.add(:base, "Ya estaba como #{paid_with_label.downcase}") if to == paid_with
    errors.add(:base, "Escribe por qué se cambia (ej. se pagó con dinero de caja, no por transferencia)") if reason.blank?
    errors.add(:base, "El motivo es muy largo (máximo 300 letras)") if reason.length > 300
    envelopes_cover_amount if to == "sobres" && errors.empty?
    if errors.empty?
      before = { paid_with: paid_with, usd_paid: self.usd_paid, usd_rate: self.usd_rate }
      assign_attributes(paid_with: to, usd_paid: usd_paid, usd_rate: nil)
      usd? ? set_usd_rate : self.usd_paid = nil
      usd_covers_amount if usd?
      assign_attributes(before) if errors.any?
    end
    return false if errors.any?

    self.previous_paid_with = before[:paid_with]
    self.paid_with_note = reason
    self.paid_with_changed_at = Time.current
    self.paid_with_changed_by = by
    self.envelope_week = nil
    assign_envelope_week
    transaction do
      next false unless save
      release_envelopes!
      draw_from_envelopes if from_envelopes?
      draw_usd_from_envelopes if usd_from_envelopes?
      true
    end
  end

  # Suppliers already used, most recent first, to suggest while typing.
  def self.known_suppliers
    where.not(supplier: [ nil, "" ]).group(:supplier).order(Arel.sql("MAX(created_at) DESC")).limit(50).pluck(:supplier)
  end

  def refunded_total = refunds.select { |r| r.persisted? && r.annulled_at.nil? }.sum { |r| r.amount.to_d }
  # Lo que de verdad se pagó: el pago menos lo que nos devolvieron.
  def net_amount = amount.to_d - refunded_total
  def refundable = [ net_amount, 0.to_d ].max
  def refunded? = refunded_total.positive?

  def from_envelopes?
    paid_with == "sobres"
  end

  def entradas_total
    return consignment_cut.total if consignment_cut
    entradas.sum { |e| e.cost.to_d } + extra_total - returns_total
  end

  def returns_total = returns.sum { |r| r.value.to_d }

  def extra_total
    arrival_tickets.select { |t| t.annulled_at.nil? }.sum { |t| t.extra_cost.to_d }
  end

  # "4 pza Chocolatín, 6 pza Concha"
  def entradas_summary
    entradas.includes(:ingredient).sort_by(&:created_at).map(&:entrada_label).join(", ")
  end

  # Lo pagado menos lo que costaron las entradas ligadas: + sobra, − falta.
  def balance
    net_amount - entradas_total
  end

  # :cuadra, :sobra (se pagó más de lo que llegó), :falta (llegó más de lo
  # que se pagó) o :sin_entradas.
  def balance_status
    return :sin_entradas if consignment_cut.nil? && entradas.empty? && arrival_tickets.none? { |t| t.annulled_at.nil? && t.opening_balance? }
    return :cuadra if balance.abs <= TOLERANCE
    balance.positive? ? :sobra : :falta
  end

  def supplier_key = self.class.normalize(supplier)

  # "fresko" == "Fresko " == "FRÉSKO": para comparar proveedores escritos a mano.
  def self.normalize(name)
    I18n.transliterate(name.to_s).downcase.squish
  end

  # Para sugerir al escribir: tiendas de Matriz y proveedores ya usados.
  def self.supplier_suggestions
    (Ingredient.active.where.not(supplier: [ nil, "" ]).distinct.pluck(:supplier).map(&:strip) + known_suppliers)
      .reject { |s| StockAlert::NO_STORE.include?(s.downcase) }
      .uniq { |s| normalize(s) }
  end

  # Pagos recientes que todavía no se completan (se pagó más de lo que ha
  # llegado, o no ha llegado nada): en Llegó mercancía se pregunta "¿Ya se pagó?".
  # Los abonos de proveedores por adelantado (ej. hielo) duran más: hasta 90 días.
  def self.open_payments(since: 14.days.ago)
    recent_ones = live.where(created_at: since..)
    abonos = live.where(created_at: 90.days.ago...since).select { |p| SupplierTerms.adelantado?(p.supplier) }.map(&:id)
    where(id: recent_ones.select(:id)).or(where(id: abonos))
      .recent.includes(:user, :entradas, :arrival_tickets, :refunds, :returns).select { |p| p.balance > TOLERANCE }
  end

  # "$850 a Fresko, Ana, hoy"
  def open_label
    day = created_at.to_date
    when_txt = day == Date.current ? "hoy" : (day == Date.yesterday ? "ayer" : created_at.in_time_zone.strftime("%d/%m"))
    paid = "$#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', amount))}"
    left = entradas.any? ? " (quedan $#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', balance))})" : ""
    "#{paid} a #{supplier}, #{user&.name || 'alguien'}, #{when_txt}#{left}"
  end

  private

  def set_usd_rate
    if usd?
      self.usd_rate ||= self.class.current_usd_rate
    else
      self.usd_paid = self.usd_rate = nil
    end
  end

  # Igual que al cobrar: los dólares tienen que cubrir el total. Además tienen
  # que existir: en la caja o en los sobres elegidos.
  def usd_covers_amount
    return if amount.to_d <= 0
    if usd_paid.to_d <= 0
      errors.add(:base, "Escribe con cuántos dólares se pagó")
    elsif usd_rate.to_d <= 0
      errors.add(:base, "Falta el tipo de cambio en Ajustes")
    elsif (usd_paid * usd_rate).round(2) < amount
      errors.add(:base, "Faltan dólares: US$#{format('%.2f', usd_paid)} equivalen a $#{format('%.2f', usd_paid * usd_rate)} y se pagan $#{format('%.2f', amount)}")
    elsif usd_from_envelopes?
      usd_envelopes_cover_amount
    else
      usd_in_drawer
    end
  end

  # Un pago de antes del último corte ya no toca la caja de ahorita.
  def usd_in_drawer
    drawer = Cash::Drawer.new
    return if !drawer.known? || (persisted? && created_at <= drawer.base.created_at)
    return if usd_paid <= drawer.usd
    errors.add(:base, "En la caja solo hay US$#{format('%.2f', drawer.usd)}. Si los dólares salieron de un sobre, elige \"Dólares de los sobres\"")
  end

  def picked_usd_envelopes
    @picked_usd_envelopes ||= CashCount.open_usd_envelopes.index_by(&:id).slice(*usd_envelope_picks.keys)
  end

  def usd_envelopes_cover_amount
    return errors.add(:base, "Elige de qué sobre salieron los dólares (el código que está escrito en el sobre)") if usd_envelope_picks.empty?
    errors.add(:base, "Uno de los sobres ya no tiene dólares o no existe: vuelve a elegir") if picked_usd_envelopes.size != usd_envelope_picks.size
    errors.add(:base, "Revisa cuántos dólares salieron de cada sobre") if usd_envelope_picks.values.any?(&:negative?)
    picked_usd_envelopes.each do |id, c|
      next if usd_envelope_picks[id] <= c.envelope_usd_balance
      errors.add(:base, "En el sobre #{c.code} solo hay US$#{format('%.2f', c.envelope_usd_balance)}")
    end
    sum = usd_envelope_picks.values.sum(0.to_d)
    return if sum == usd_paid.to_d.round(2)
    errors.add(:base, "Los dólares de los sobres suman US$#{format('%.2f', sum)} y tienen que ser US$#{format('%.2f', usd_paid)}")
  end

  def draw_usd_from_envelopes
    usd_envelope_picks.each { |id, v| envelope_draws.create!(cash_count: picked_usd_envelopes.fetch(id), amount: 0, usd_amount: v) }
  end

  # La semana del sobre del que salió (si fueron varios, la del más nuevo).
  def assign_envelope_week
    return unless from_envelopes?
    self.envelope_week = EnvelopeWeek.for(picked_envelopes.values.map(&:created_at).max.in_time_zone).start
  end

  def required_fields
    if supplier.blank?
      errors.add(:base, "Escribe a qué proveedor se le pagó")
    elsif supplier.length > 80
      errors.add(:base, "El nombre del proveedor es muy largo")
    end
    errors.add(:base, "Elige con qué se pagó") unless PAID_WITH.key?(paid_with)
    if description.blank?
      errors.add(:base, "Escribe qué se pagó")
    elsif description.length > 200
      errors.add(:base, "La descripción es muy larga (máximo 200 letras)")
    end
    if amount.nil? || amount <= 0
      errors.add(:base, "Escribe la cantidad pagada")
    elsif amount > 100_000
      errors.add(:base, "La cantidad es demasiado alta")
    end
  end

  def photo_is_image
    return unless photo.attached?
    errors.add(:base, "La foto debe ser una imagen") unless photo.blob.content_type.to_s.start_with?("image/")
    errors.add(:base, "La foto pesa más de 15 MB") if photo.blob.byte_size > MAX_PHOTO
  end
end
