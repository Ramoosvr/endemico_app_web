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

  belongs_to :user
  has_one_attached :photo
  # Las entradas de "Llegó mercancía" que cubre este pago (bot Paco).
  has_many :entradas, class_name: "InventoryMovement", dependent: :nullify
  # Tickets pagados con este pago: sus otros cargos (envío…) también cuentan.
  has_many :arrival_tickets, dependent: :nullify

  # Diferencia permitida para decir que cuadra (redondeos).
  TOLERANCE = 1

  validate :required_fields
  validate :photo_is_image

  before_create :assign_envelope_week

  scope :recent, -> { order(created_at: :desc) }

  def paid_with_label
    PAID_WITH[paid_with] || "—"
  end

  # Suppliers already used, most recent first, to suggest while typing.
  def self.known_suppliers
    where.not(supplier: [ nil, "" ]).group(:supplier).order(Arel.sql("MAX(created_at) DESC")).limit(50).pluck(:supplier)
  end

  def from_envelopes?
    paid_with == "sobres"
  end

  def entradas_total
    entradas.sum { |e| e.cost.to_d } + extra_total
  end

  def extra_total
    arrival_tickets.select { |t| t.annulled_at.nil? }.sum { |t| t.extra_cost.to_d }
  end

  # "4 pza Chocolatín, 6 pza Concha"
  def entradas_summary
    entradas.includes(:ingredient).sort_by(&:created_at).map(&:entrada_label).join(", ")
  end

  # Lo pagado menos lo que costaron las entradas ligadas: + sobra, − falta.
  def balance
    amount.to_d - entradas_total
  end

  # :cuadra, :sobra (se pagó más de lo que llegó), :falta (llegó más de lo
  # que se pagó) o :sin_entradas.
  def balance_status
    return :sin_entradas if entradas.empty?
    return :cuadra if balance.abs <= TOLERANCE
    balance.positive? ? :sobra : :falta
  end

  def supplier_key = self.class.normalize(supplier)

  # "fresko" == "Fresko " == "FRÉSKO": para comparar proveedores escritos a mano.
  def self.normalize(name)
    I18n.transliterate(name.to_s).downcase.squish
  end

  # Proveedores que se pagan después (Ajustes → Slack → Paco): no salen en
  # el recordatorio del cierre.
  def self.credit_suppliers
    Setting.get(:paco_credit_suppliers).to_s.split(/[,\n]/).map { |n| normalize(n) }.reject(&:blank?).to_set
  end

  def self.credit?(name) = credit_suppliers.include?(normalize(name))

  # Para sugerir al escribir: tiendas de Matriz y proveedores ya usados.
  def self.supplier_suggestions
    (Ingredient.active.where.not(supplier: [ nil, "" ]).distinct.pluck(:supplier).map(&:strip) + known_suppliers)
      .reject { |s| StockAlert::NO_STORE.include?(s.downcase) }
      .uniq { |s| normalize(s) }
  end

  # Pagos recientes que todavía no se completan (se pagó más de lo que ha
  # llegado, o no ha llegado nada): en Llegó mercancía se pregunta "¿Ya se pagó?".
  def self.open_payments(since: 14.days.ago)
    where(created_at: since..).recent.includes(:user, :entradas, :arrival_tickets).select { |p| p.balance > TOLERANCE }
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

  # This week's envelopes if they cover the payment; otherwise last week's
  # (e.g. a Monday morning, before any cierre of the new week).
  def assign_envelope_week
    return unless from_envelopes?
    week = EnvelopeWeek.for(created_at || Time.current)
    self.envelope_week = week.available >= amount.to_d ? week.start : week.previous.start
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
