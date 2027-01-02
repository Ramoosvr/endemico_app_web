# Un ticket de "Llegó mercancía": todo lo que llegó junto de un proveedor, con
# la foto del ticket (obligatoria). Cada insumo es un InventoryMovement "compra".
class ArrivalTicket < ApplicationRecord
  MAX_PHOTO = SupplierPayment::MAX_PHOTO

  belongs_to :user
  belongs_to :supplier_payment, optional: true
  has_one_attached :photo
  has_many :entradas, class_name: "InventoryMovement", dependent: :nullify

  validates :supplier, presence: true, length: { maximum: 80 }
  validates :extra_cost, numericality: { greater_than_or_equal_to: 0, less_than: 100_000 }
  validates :extra_note, length: { maximum: 80 }

  scope :live, -> { where(annulled_at: nil) }
  # "Pago pendiente": llegó y se quedó a deber (no se ligó a ningún pago).
  scope :pending_payment, -> { live.where(supplier_payment_id: nil) }

  # Lo que falta pagar del ticket: sus insumos sin pago (no anulados) más los
  # otros cargos (envío…). annulled: ids de entradas anuladas, para no repetir la consulta.
  def owed(annulled = InventoryMovement.annulled_entrada_ids)
    return 0.to_d if annulled_at || supplier_payment_id
    unpaid_entradas(annulled).sum { |e| e.cost.to_d } + extra_cost.to_d
  end

  def unpaid_entradas(annulled = InventoryMovement.annulled_entrada_ids)
    entradas.select { |e| e.supplier_payment_id.nil? && e.quantity.to_d.positive? && e.cost.to_d.positive? && !annulled.include?(e.id) }
  end

  def days_owed(today = Date.current) = (today - created_at.to_date).to_i

  # Qué es lo que se debe, en palabras (Deudas, Slack).
  def owed_label(annulled = InventoryMovement.annulled_entrada_ids)
    return "Saldo anterior#{" · #{note}" if note.present?}" if opening_balance?
    unpaid_entradas(annulled).map(&:entrada_label).join(", ")
  end

  # Deudas abiertas, la más vieja primero, agrupadas por proveedor:
  # [{ supplier:, total:, oldest:, consigna:, tickets: [{ ticket:, owed:, entradas: }] }], la deuda más grande primero.
  # consigna: es "a consigna" en Ajustes (se paga el día de corte, solo lo vendido).
  def self.debts
    annulled = InventoryMovement.annulled_entrada_ids
    rows = pending_payment.includes(:user, entradas: :ingredient, photo_attachment: :blob).order(:created_at).filter_map do |t|
      owed = t.owed(annulled)
      { ticket: t, owed: owed, entradas: t.unpaid_entradas(annulled) } if owed.positive?
    end
    returns = SupplierReturn.pending_by_supplier
    consigna = ConsignmentAccount.all.select(&:any?)
    keys = consigna.map(&:key)
    rows = rows.reject { |r| keys.include?(SupplierPayment.normalize(r[:ticket].supplier)) }
    debts = rows.group_by { |r| SupplierPayment.normalize(r[:ticket].supplier) }.map do |key, list|
      supplier = list.first[:ticket].supplier
      # Lo que se le regresó y sigue pendiente se descuenta de lo que se le debe.
      back = returns.fetch(key, [])
      { supplier: supplier, total: [ list.sum { |r| r[:owed] } - back.sum(&:value), 0.to_d ].max, returns: back,
        oldest: list.first[:ticket].created_at, tickets: list, consigna: list.all? { |r| r[:ticket].consignment? } }
    end
    # A consigna solo se debe lo vendido (ConsignmentAccount).
    debts += consigna.select { |a| a.total.positive? }.map do |a|
      { supplier: a.supplier, total: a.total, returns: a.returns, oldest: a.oldest, consigna: true, account: a,
        tickets: a.tickets.map { |t| { ticket: t, owed: t.owed(annulled), entradas: t.unpaid_entradas(annulled) } } }
    end
    debts.sort_by { |d| -d[:total] }
  end

  # Después de registrar o corregir un pago: los tickets que quedaron con todo
  # pagado salen de Deudas (se ligan al pago, así sus otros cargos cuentan en
  # el cuadre) y los que el pago dejó de cubrir vuelven a Deudas.
  def self.settle!(payment)
    annulled = InventoryMovement.annulled_entrada_ids
    ids = payment.entradas.where.not(arrival_ticket_id: nil).distinct.pluck(:arrival_ticket_id)
    live.where(id: ids, supplier_payment_id: nil).includes(:entradas).each do |t|
      t.update_columns(supplier_payment_id: payment.id) if t.unpaid_entradas(annulled).empty?
    end
    live.where(supplier_payment_id: payment.id).includes(:entradas).each do |t|
      t.update_columns(supplier_payment_id: nil) if t.unpaid_entradas(annulled).any?
    end
  end

  # Admin, en Deudas: lo que ya se le debía al proveedor antes de usar el POS.
  def self.open_balance!(supplier:, amount:, note:, user:)
    create!(supplier: supplier, user: user, opening_balance: true, extra_cost: amount,
            extra_note: "Saldo anterior", note: note.presence,
            consignment: SupplierTerms.consigna?(supplier))
  end

  def invoice_label = invoice? ? "Con factura" : "Sin factura"
  validate :photo_required

  private

  def photo_required
    return if opening_balance? # saldo anterior: no hay ticket que fotografiar

    if !photo.attached?
      errors.add(:base, "Tómale foto al ticket")
    elsif !photo.blob.content_type.to_s.start_with?("image/")
      errors.add(:base, "La foto del ticket debe ser una imagen")
    elsif photo.blob.byte_size > MAX_PHOTO
      errors.add(:base, "La foto pesa más de 15 MB")
    end
  end
end
