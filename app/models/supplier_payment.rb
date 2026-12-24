# "Pago a proveedores": what a barista paid a supplier, with an optional
# photo of the ticket. It does not touch stock. Cash can come from two places:
# "sobres" (the week's envelopes, see EnvelopeWeek) or "efectivo" (the drawer,
# subtracted from the shift's cierre).
class SupplierPayment < ApplicationRecord
  MAX_PHOTO = 15.megabytes
  PAID_WITH = {
    "sobres" => "Dinero semanal (sobres)",
    "efectivo" => "Efectivo de caja (ventas de hoy)",
    "transferencia" => "Transferencia",
    "tarjeta" => "Tarjeta"
  }.freeze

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

  # Diferencia permitida para decir que cuadra (redondeos).
  TOLERANCE = 1

  validate :required_fields
  validate :photo_is_image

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
    errors.add(:base, "Escribe por qué se anula (ej. se registró dos veces)") if reason.blank?
    errors.add(:base, "El motivo es muy largo (máximo 300 letras)") if reason.length > 300
    return false if errors.any?

    transaction do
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

  def paid_with_changed? = paid_with_changed_at.present?

  def previous_paid_with_label
    PAID_WITH[previous_paid_with] || "—"
  end

  # El admin corrige con qué se pagó (transferencia → efectivo, sobres → caja…)
  # y escribe por qué. Si ahora es de sobres, dice de cuáles salió
  # (envelope_picks); si deja de serlo, se regresa a los sobres. El efectivo de caja cuenta
  # en Efectivo e Ingresos y egresos al momento; un corte ya cerrado guarda lo
  # que había cuando se hizo.
  def change_paid_with!(to:, reason:, by:)
    to = to.to_s
    reason = reason.to_s.squish
    errors.add(:base, "Este pago está anulado") if annulled?
    errors.add(:base, "Elige con qué se pagó") unless PAID_WITH.key?(to)
    errors.add(:base, "Ya estaba como #{paid_with_label.downcase}") if to == paid_with
    errors.add(:base, "Escribe por qué se cambia (ej. se pagó con dinero de caja, no por transferencia)") if reason.blank?
    errors.add(:base, "El motivo es muy largo (máximo 300 letras)") if reason.length > 300
    envelopes_cover_amount if to == "sobres" && errors.empty?
    return false if errors.any?

    self.previous_paid_with = paid_with
    self.paid_with = to
    self.paid_with_note = reason
    self.paid_with_changed_at = Time.current
    self.paid_with_changed_by = by
    self.envelope_week = nil
    assign_envelope_week
    transaction do
      next false unless save
      release_envelopes!
      draw_from_envelopes if from_envelopes?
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
    return :sin_entradas if entradas.empty? && arrival_tickets.none? { |t| t.annulled_at.nil? && t.opening_balance? }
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
