# Mercancía que no se vendió y se le regresó al proveedor (Calido y The Pie;
# lo de Fresko no se puede regresar). Baja del stock y no es merma.
#   - Pendiente: el proveedor nos debe esas piezas. Si se le debe dinero, se
#     descuenta en Deudas y al registrar su pago queda ligada (descontada).
#   - Repuesto: trajo piezas nuevas; regresan al stock.
#   - Dinero: nos lo regresó en dinero (se anota aparte en Proveedores).
class SupplierReturn < ApplicationRecord
  SUPPLIERS = [ "calido", "the pie" ].freeze
  RESOLUTIONS = { "repuesto" => "Lo repusieron", "dinero" => "Regresaron el dinero" }.freeze
  KIND = "devolucion_proveedor".freeze

  belongs_to :ingredient
  belongs_to :user
  belongs_to :inventory_movement, optional: true
  belongs_to :supplier_payment, optional: true
  belongs_to :resolved_by, class_name: "User", optional: true
  belongs_to :annulled_by, class_name: "User", optional: true

  validate :valid_return, on: :create

  scope :live, -> { where(annulled_at: nil) }
  scope :pending, -> { live.where(resolution: nil, supplier_payment_id: nil) }
  scope :recent, -> { order(created_at: :desc, id: :desc) }

  # Los insumos que sí se pueden regresar.
  def self.returnable
    Ingredient.active.where.not(supplier: [ nil, "" ]).order(:supplier, :name)
              .select { |i| SUPPLIERS.include?(SupplierPayment.normalize(i.supplier)) }
  end

  # De un proveedor a consigna: lo que no se vende se lo lleva, nunca es merma.
  def self.consigna?(ingredient)
    SUPPLIERS.include?(SupplierPayment.normalize(ingredient.supplier)) && SupplierTerms.consigna?(ingredient.supplier)
  end

  # { "calido" => [devoluciones pendientes] }
  def self.pending_by_supplier
    pending.includes(:ingredient).order(:created_at).group_by(&:supplier_key)
  end

  def supplier_key = SupplierPayment.normalize(supplier)
  def pending? = annulled_at.nil? && resolution.nil? && supplier_payment_id.nil?
  def label = "#{quantity} #{ingredient.unit} #{ingredient.name}"

  def status_label
    return "Anulada" if annulled_at
    return "Descontada de su pago" if supplier_payment_id
    RESOLUTIONS[resolution] || "Pendiente"
  end

  # Registra la devolución y baja el stock. false si algo falta.
  def register!
    ok = false
    ingredient&.with_lock do
      next unless save
      mv = ingredient.apply_movement!(-quantity, kind: KIND, user: user, note: "Se regresó a #{supplier} · se lo llevó #{handed_to}")
      update_columns(inventory_movement_id: mv.id, value: (quantity * mv.unit_cost.to_d).round(2))
      ok = true
    end
    errors.add(:base, "Elige qué se regresa") if ingredient.nil?
    ok
  end

  def resolve!(how:, by:)
    with_lock do
      next false unless pending? && RESOLUTIONS.key?(how)
      update!(resolution: how, resolved_at: Time.current, resolved_by: by)
      put_back!(by, "#{supplier} repuso lo que se le regresó (devolución ##{id})") if how == "repuesto"
      true
    end
  end

  # Un error al registrarla: solo admin, y solo si sigue pendiente.
  def annul!(by:)
    with_lock do
      next false unless pending?
      update!(annulled_at: Time.current, annulled_by: by)
      put_back!(by, "Se anuló la devolución ##{id} a #{supplier}")
      true
    end
  end

  private

  def put_back!(by, note)
    ingredient.apply_movement!(quantity, kind: KIND, user: by, note: note)
  end

  def valid_return
    return errors.add(:base, "Elige qué se regresa") if ingredient.nil?
    unless SUPPLIERS.include?(SupplierPayment.normalize(ingredient.supplier))
      return errors.add(:base, "#{ingredient.name} no se puede regresar al proveedor")
    end
    self.supplier = ingredient.supplier.to_s.squish
    self.handed_to = handed_to.to_s.squish.first(80)
    errors.add(:base, "Escribe quién se lo llevó") if handed_to.blank?
    if quantity.to_i <= 0
      errors.add(:base, "Escribe cuántas piezas se regresan")
    elsif quantity > ingredient.stock.to_d
      errors.add(:base, "Solo hay #{ingredient.stock.to_i} #{ingredient.unit} de #{ingredient.name}")
    end
  end
end
