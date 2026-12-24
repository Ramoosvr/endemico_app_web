# Cuenta abierta: el cliente se sienta, pide en varias rondas y paga al final.
#
# - Lo que se manda a barra (send_to_bar!) descuenta inventario en ese momento,
#   para que el conteo de stock del corte cuadre aunque no se haya cobrado.
# - La venta cuenta cuando se cobra (complete!), en el corte de ese turno.
# - Quitar algo ya mandado lo regresa al stock, o a merma si ya se preparó.
module Tabbable
  extend ActiveSupport::Concern

  SERVICE_MODES = { "here" => "Para aquí", "to_go" => "Para llevar" }.freeze

  included do
    validates :service_mode, inclusion: { in: SERVICE_MODES.keys }, allow_nil: true

    scope :open_tabs, -> { open.where(tab: true) }
    # Con algo pedido: las que hay que cobrar antes de cerrar la noche.
    scope :unpaid_tabs, -> { open_tabs.where(id: OrderItem.select(:order_id)) }
    scope :tabs_to_make, -> { open_tabs.where(id: OrderItem.to_make.select(:order_id)) }
  end

  def open_tab? = tab? && status == "open"
  def service_label = SERVICE_MODES[service_mode]
  def unsent_items = order_items.select { |i| i.sent_at.nil? }
  def items_to_make = order_items.select(&:to_make?)

  # Manda a barra lo que falta de la cuenta. Regresa cuántas piezas se mandaron.
  def send_to_bar!
    with_lock do
      raise ArgumentError, "Esa cuenta ya se cerró." unless open_tab?
      items = order_items.where(sent_at: nil).includes(Order::DEDUCTION_INCLUDES).to_a
      now = Time.current
      items.each do |item|
        consume_inventory_for!(item)
        item.update_column(:sent_at, now)
      end
      items.sum { |i| i.quantity.to_i }
    end
  end

  # Quita de la cuenta algo que ya se había mandado a barra.
  def remove_sent_item!(item, user:, prepared:)
    with_lock do
      raise ArgumentError, "Esa cuenta ya se cerró." unless open_tab?
      undo_sent_item!(item, user: user, prepared: prepared, note: "#{tab_note}: se quitó #{item.product.name}")
      InventoryMovement.where(order_item_id: item.id).update_all(order_item_id: nil)
      item.destroy!
      order_items.reset
      recalc_total!
    end
  end

  # El cliente se fue sin pagar (o la cuenta se abrió por error): no es venta.
  # Lo marcado como hecho siempre va a merma; lo demás según `prepared`.
  def cancel_tab!(user:, reason:, prepared:)
    if reason.to_s.strip.length < Order::REFUND_REASON_MIN
      raise ArgumentError, "Escribe el motivo (mínimo #{Order::REFUND_REASON_MIN} letras)."
    end

    with_lock do
      raise ArgumentError, "Esa cuenta ya se cerró." unless open_tab?
      order_items.includes(:product).to_a.each do |item|
        next item.destroy! if item.sent_at.nil?
        undo_sent_item!(item, user: user, prepared: prepared || item.prepared_at.present?,
                              note: "#{tab_note} sin pagar: #{reason.to_s.strip}")
      end
      order_items.reset
      recalc_total!
      update!(status: "cancelled", refund_reason: reason.to_s.strip, refunded_by_user: user,
              refunded_at: Time.current, refund_prepared: prepared)
    end
  end

  # Cuenta vacía: se borra sin PIN, no tiene nada que cobrar.
  def discard_empty_tab!
    with_lock do
      raise ArgumentError, "Esa cuenta tiene productos: cóbrala o ciérrala con motivo." if !open_tab? || order_items.exists?
      destroy!
    end
  end

  private

  def tab_note = "Cuenta ##{id} (#{customer_name})"

  def undo_sent_item!(item, user:, prepared:, note:)
    used = return_inventory_for!(item, user: user, note: note)
    return unless prepared

    product = item.product
    product.update!(stock: [ product.stock.to_i - item.quantity.to_i, 0 ].max)
    used.each do |ingredient, amount|
      Merma.create!(ingredient: ingredient, user: user, amount: amount, reason: note, motive: "Devolución ya preparada")
    end
  end
end
