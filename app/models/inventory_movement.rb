# Every change to an ingredient's stock, signed (negative = goes out).
class InventoryMovement < ApplicationRecord
  KINDS = {
    "venta"             => "Venta",
    "devolucion"        => "Devolución (regresa al stock)",
    "devolucion_merma"  => "Devolución ya preparada (merma)",
    "merma"             => "Merma",
    "prueba"            => "Prueba de bebida nueva",
    "devolucion_proveedor" => "Devolución a proveedor",
    "compra"            => "Compra",
    "produccion"        => "Preparación (sándwiches y aderezos)",
    "ajuste"            => "Ajuste manual",
    "carga_inicial"     => "Carga inicial desde Matriz"
  }.freeze

  belongs_to :ingredient
  belongs_to :user, optional: true
  belongs_to :order, optional: true
  belongs_to :order_item, optional: true
  # Llegó mercancía: el pago a proveedor que cubre esta entrada (bot Paco).
  belongs_to :supplier_payment, optional: true
  belongs_to :arrival_ticket, optional: true
  belongs_to :drink_test, optional: true
  belongs_to :price_reviewed_by, class_name: "User", optional: true
  # Por caducar: quién dijo qué pasó con lo que quedaba de esta entrada.
  belongs_to :expiry_handled_by, class_name: "User", optional: true
  EXPIRY_OUTCOMES = { "merma" => "A merma por caducado", "usado" => "Ya se había usado" }.freeze

  PRICE_REVIEWS = { "una_vez" => "Fue de una vez", "actualizar_matriz" => "Actualizar Matriz" }.freeze

  validates :kind, inclusion: { in: KINDS.keys }

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  ANNUL_NOTE = "Anulación de entrada #".freeze

  # Entradas de "Llegó mercancía" (compras positivas) que no se anularon.
  def self.live_entradas
    where(kind: "compra").where("quantity > 0").where.not(id: annulled_entrada_ids)
  end

  # Entradas con costo que todavía no tienen pago ligado.
  def self.unpaid_entradas
    live_entradas.where(supplier_payment_id: nil).where.not(cost: nil).where("cost > 0")
  end

  # Las que se pueden ligar a un pago: las recientes y, sin importar la fecha,
  # las de un ticket que se dejó con pago pendiente (Deudas / Buró de crédito).
  def self.payable_entradas(since:)
    unpaid_entradas.where("inventory_movements.created_at >= ? OR inventory_movements.arrival_ticket_id IS NOT NULL", since)
  end

  def self.annulled_entrada_ids
    where(kind: "compra").where("note LIKE ?", "#{ANNUL_NOTE}%").pluck(:note).map { |n| n[/#(\d+)/, 1].to_i }
  end

  def supplier_key = SupplierPayment.normalize(supplier)

  # ── Precio real contra Matriz (Diego 13/12: afecta la utilidad) ──
  # unit_cost se guarda al crear el movimiento: el costo de Matriz de ese día.
  PRICE_TOLERANCE_PCT = 2

  # Lo que habría costado con el precio de Matriz; nil si Matriz no tiene costo.
  def matriz_cost
    return nil if unit_cost.to_d <= 0 || quantity.to_d <= 0
    (quantity.to_d * unit_cost.to_d).round(2)
  end

  # + se pagó más caro que Matriz (baja la utilidad), − más barato.
  def price_diff
    return nil if cost.nil? || matriz_cost.nil?
    cost.to_d - matriz_cost
  end

  def price_diff_pct
    return nil if price_diff.nil? || matriz_cost.zero?
    (price_diff / matriz_cost * 100).round(1)
  end

  def price_differs?
    pct = price_diff_pct
    !pct.nil? && pct.abs > PRICE_TOLERANCE_PCT && price_diff.abs >= 1
  end

  # Precio pagado por unidad del insumo (para comparar con Matriz hoy).
  def paid_unit_cost
    return nil if cost.nil? || quantity.to_d <= 0
    cost.to_d / quantity.to_d
  end

  # "Actualizar Matriz" queda resuelto cuando Matriz ya trae ese precio.
  def matriz_updated?
    now = ingredient.effective_unit_cost.to_d
    paid = paid_unit_cost
    return false if paid.nil? || now <= 0
    ((now - paid).abs / paid * 100) <= PRICE_TOLERANCE_PCT
  end

  # Se compró a otro proveedor que la tienda de Matriz (casi siempre la razón del cambio).
  def other_supplier?
    tienda = StockAlert.tienda(ingredient)
    tienda.present? && supplier.present? && SupplierPayment.normalize(tienda) != supplier_key
  end

  # "+$40 (+12.5%) vs inventario $320"
  def price_diff_label
    return nil unless price_differs?
    sign = price_diff.positive? ? "+" : "−"
    money = ->(x) { "$" + ActiveSupport::NumberHelper.number_to_delimited(format("%.2f", x.to_d.abs)).sub(/\.00\z/, "") }
    "#{sign}#{money.call(price_diff)} (#{sign}#{price_diff_pct.abs.to_s.sub(/\.0\z/, '')}%) vs inventario #{money.call(matriz_cost)}"
  end

  # "4 pza Chocolatín"
  def entrada_label
    qty = quantity.to_d.round(3).to_s("F").sub(/\.0+\z/, "")
    "#{qty} #{ingredient.unit} #{ingredient.name}"
  end

  def kind_label
    KINDS[kind] || kind
  end
end
