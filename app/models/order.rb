class Order < ApplicationRecord
  STATUSES = %w[open completed cancelled refunded].freeze
  # Every refund needs a written reason at least this long.
  REFUND_REASON_MIN = 10
  PAYMENT_METHODS = %w[efectivo tarjeta transferencia dolares cortesía dividido app].freeze
  # Methods offered for new charges and edits. "transferencia" stays valid in
  # PAYMENT_METHODS so past sales keep showing in reports and cortes.
  # "dividido" is charged through its own form (with payment_splits), so it is
  # not offered as a plain method.
  # "app" = pagado en la app de clientes (Stripe o su saldo): nunca se cobra en caja.
  ACCEPTED_PAYMENT_METHODS = (PAYMENT_METHODS - %w[transferencia dividido app]).freeze
  SOURCES = %w[pos app].freeze
  APP_STATUSES = %w[received preparing ready completed refunded].freeze
  # Esperando que el cliente elija otra cosa en la app ("No se puede → ofrecer un cambio").
  APP_SWAP_STATUS = "swap_offered".freeze
  SPLIT_METHODS = %w[efectivo tarjeta dolares].freeze

  # Lo que se carga de cada línea para descontar su inventario.
  DEDUCTION_INCLUDES = [
    :removed_ingredients,
    :extras,
    { chosen_options: { option_choice: [ :ingredient, { option_choice_ingredients: :ingredient } ] },
      product: [ { product_ingredients: :ingredient }, { recipe_lines: :ingredient } ] }
  ].freeze

  belongs_to :user
  belongs_to :barista, optional: true
  belongs_to :refunded_by_user, class_name: "User", optional: true
  belongs_to :payment_method_changed_by_user, class_name: "User", optional: true
  has_many :order_items, -> { order(:id) }, dependent: :destroy, inverse_of: :order

  # Foto del ticket para facturar (Backoffice > Facturación).
  has_one_attached :ticket_photo

  validates :status, inclusion: { in: STATUSES }
  validate :ticket_photo_is_image
  validates :payment_method, inclusion: { in: PAYMENT_METHODS }, allow_nil: true

  scope :open,      -> { where(status: "open") }
  include Tabbable

  scope :completed, -> { where(status: "completed") }
  scope :refunded,  -> { where(status: "refunded") }
  # Los pedidos de la app tienen su propia pantalla ("Pedidos de la app").
  scope :pending_preparation, -> { where(status: "completed", prepared_at: nil, source: "pos") }
  scope :from_app, -> { where(source: "app") }
  scope :app_in_progress, -> { from_app.completed.where(app_status: %w[received swap_offered preparing ready]) }
  scope :prepared,            -> { where.not(prepared_at: nil) }

  def price_for(product)
    staff? ? product.cost.to_d : product.price.to_d
  end

  def extra_for(amount)
    staff? ? 0.to_d : amount.to_d
  end

  # A chosen option's extra. For a barista only sizes change the price, to
  # what that size costs us.
  def choice_extra_for(product, choice, amount)
    return amount.to_d unless staff?
    choice.option_group.size? ? OptionChoice.staff_size_delta(product, choice) : 0.to_d
  end

  # Si la promo navideña elegida todavía no se cumple, el mensaje para el barista.
  def promo_blocker
    return nil if promo.blank?
    result = Orders::ChristmasPromo.evaluate(self)
    return nil if result.ok?
    "La #{Orders::ChristmasPromo.label(promo)} todavía no aplica: #{result.missing} O quita la promo."
  end

  def recalc_total!
    # Promo navideña: ajusta el descuento de cada línea antes de sumar.
    Orders::ChristmasPromo.refresh!(self) if promo.present? || order_items.where("promo_discount > 0").exists?
    update!(total: order_items.sum(:line_total))
  end

  # Monto cobrado por método. Para pagos divididos reparte según payment_splits.
  def amounts_by_method
    if payment_method == "dividido" && payment_splits.present?
      payment_splits.each_with_object(Hash.new(0.to_d)) do |s, h|
        h[s["method"]] += s["amount"].to_d
      end
    elsif payment_method.present?
      { payment_method => total.to_d }
    else
      {}
    end
  end

  # Dólares que entraron a la caja por este pedido, en US$ (no en pesos).
  # Usa lo recibido en dólares; si no se anotó, convierte con el tipo de
  # cambio del pedido (o el de Ajustes).
  def usd_amount
    mxn =
      case payment_method
      when "dolares"
        return usd_received.to_d if usd_received.to_d.positive?
        total.to_d
      when "dividido" then amounts_by_method["dolares"].to_d
      else 0.to_d
      end
    return 0.to_d unless mxn.positive?
    rate = usd_rate.to_d.positive? ? usd_rate.to_d : Setting.get("usd_rate").to_d
    rate.positive? ? (mxn / rate).round(2) : 0.to_d
  end

  def split_summary
    return nil unless payment_method == "dividido" && payment_splits.present?
    payment_splits.map { |s| "#{s['method']} $#{format('%.2f', s['amount'].to_d)}" }.join(" + ")
  end

  def complete!(payment_method: nil, usd_received: nil, usd_rate: nil, cash_received: nil, payment_splits: nil)
    transaction do
      order_items.includes(DEDUCTION_INCLUDES).each do |item|
        # En una cuenta, lo que ya se mandó a barra ya descontó su inventario.
        next if item.sent_at
        consume_inventory_for!(item)
        item.update_column(:sent_at, Time.current) if tab?
      end
      attrs = { status: "completed", completed_at: Time.current }
      attrs[:payment_method] = payment_method if payment_method.present?
      attrs[:usd_received]   = usd_received   if usd_received.present?
      attrs[:usd_rate]       = usd_rate       if usd_rate.present?
      attrs[:cash_received]  = cash_received  if cash_received.present?
      attrs[:payment_splits] = payment_splits if payment_splits.present?
      # Cuenta donde la barra ya entregó todo: no vuelve a salir por hacer.
      if tab? && order_items.where(prepared_at: nil).none?
        attrs[:prepared_at] = order_items.maximum(:prepared_at)
      end
      update!(attrs)
    end
  end

  def usd_change_mxn
    return nil unless usd_received.to_f.positive? && usd_rate.to_f.positive?
    (usd_received.to_d * usd_rate.to_d) - total.to_d
  end

  # Pesos que entraron a la caja por este pedido.
  def drawer_cash = amounts_by_method["efectivo"].to_d

  # Pesos que salieron de la caja como cambio de una venta en dólares.
  def drawer_usd_change
    payment_method == "dolares" ? [ usd_change_mxn.to_d, 0.to_d ].max.round(2) : 0.to_d
  end

  def from_app?
    source == "app"
  end

  # Lo que pagó el cliente en la app. Mientras espera un cambio, la línea que no
  # se pudo preparar ya no está en el pedido, pero sigue pagada.
  def app_charged_total
    swap = app_status == APP_SWAP_STATUS ? (app_swap || {}) : {}
    total.to_d + swap["unit_price"].to_d * swap["quantity"].to_i
  end

  # Cobro que no se puede editar: terminal Clip o saldo/pago de la app.
  def payment_locked?
    paid_with_clip? || payment_method == "app"
  end

  def paid_with_clip?
    clip_request_id.present? && clip_status == "approved"
  end

  def payment_method_changed?
    payment_method_changed_at.present?
  end

  # Fixes the payment method of a completed order. Totals, cortes and reports
  # read payment_method live, so they follow. Inventory is untouched: the
  # products did not change. Keeps the first method the order was charged with.
  def change_payment_method!(method:, user:, cash_received: nil, usd_received: nil, usd_rate: nil)
    raise ArgumentError, "Solo se puede editar un pedido cobrado" unless status == "completed"
    raise ArgumentError, "Este pedido se cobró con la terminal Clip y no se puede cambiar" if paid_with_clip?
    raise ArgumentError, "Este pedido se pagó en la app y no se puede cambiar" if from_app? || payment_method == "app"
    raise ArgumentError, "Método de pago inválido" unless ACCEPTED_PAYMENT_METHODS.include?(method)

    update!(
      payment_method: method,
      cash_received: method == "efectivo" ? cash_received : nil,
      usd_received:  method == "dolares"  ? usd_received  : nil,
      usd_rate:      method == "dolares"  ? usd_rate      : nil,
      payment_method_original: payment_method_original.presence || payment_method,
      payment_method_changed_at: Time.current,
      payment_method_changed_by_user: user
    )
  end

  # prepared: true  -> the drinks were already made: what they used goes to
  #                   merma and does not come back to stock.
  # prepared: false -> nothing was made: every ingredient goes back to stock.
  # Orders sold before recipes existed have no movements, so stock is untouched.
  def refund!(reason:, user:, prepared: false)
    raise ArgumentError, "Solo se pueden devolver pedidos completados" unless status == "completed"
    if reason.to_s.strip.length < REFUND_REASON_MIN
      raise ArgumentError, "escribe el motivo de la devolución (mínimo #{REFUND_REASON_MIN} letras)"
    end

    transaction do
      order_items.includes(:product).each do |item|
        product = item.product
        product.update!(stock: product.stock.to_i + item.quantity.to_i) unless prepared
      end

      note = "Devolución pedido ##{id}#{reason.present? ? ": #{reason.to_s.strip}" : ""}"
      sales = InventoryMovement.where(order_id: id, kind: "venta").includes(:ingredient)
      # Líneas que ya se regresaron al stock antes (cambio ofrecido en un pedido de la app).
      returned = InventoryMovement.where(order_id: id, kind: "devolucion").group(:ingredient_id).sum(:quantity)
      sales.group_by(&:ingredient).each do |ingredient, movements|
        used = movements.sum { |m| -m.quantity.to_d } - returned.fetch(ingredient.id, 0).to_d
        next unless used.positive?

        if prepared
          Merma.create!(ingredient: ingredient, user: user, amount: used, reason: note, skip_stock: true)
          ingredient.inventory_movements.create!(kind: "devolucion_merma", quantity: 0, stock_after: ingredient.stock,
                                                 order: self, user: user, note: "#{used} #{ingredient.unit} a merma")
        else
          ingredient.apply_movement!(used, kind: "devolucion", order: self, user: user, note: note)
        end
      end

      update!(
        status: "refunded",
        refunded_at: Time.current,
        refund_reason: reason.to_s.strip.presence,
        refunded_by_user: user,
        refund_prepared: prepared
      )
    end
  end

  # Descuenta el inventario de una línea: al cobrar, al mandar una cuenta a barra,
  # o al agregar el cambio que eligió el cliente en la app.
  #
  # Prepared products (Sandwich) used their ingredients when prepared: the sale
  # deducts only what the customer picks (aderezo). The ones beyond what was
  # prepared are made on the spot: whole recipe.
  def consume_inventory_for!(item)
    product = item.product
    prepared = [ [ product.stock.to_i, 0 ].max, item.quantity.to_i ].min
    product.update!(stock: [ product.stock.to_i - item.quantity.to_i, 0 ].max)
    if product.batch_production?
      consume_batch_ingredients_for(item, prepared)
    else
      consume_ingredients_for(item)
    end
  end

  # Regresa al stock lo que descontó una línea que no se preparó y se quita del
  # pedido. Devuelve [[insumo, cantidad], ...] de lo que regresó.
  def return_inventory_for!(item, user:, note:)
    item.product.update!(stock: item.product.stock.to_i + item.quantity.to_i)
    InventoryMovement.where(order_item_id: item.id, kind: "venta").includes(:ingredient)
                     .group_by(&:ingredient).filter_map do |ingredient, movements|
      used = movements.sum { |m| -m.quantity.to_d }
      next unless used.positive?
      ingredient.apply_movement!(used, kind: "devolucion", order: self, user: user, note: note)
      [ ingredient, used ]
    end
  end

  private

  def apply_sale_amounts(item, amounts)
    transaction(requires_new: true) do
      amounts.each do |ingredient, amount|
        next unless amount.positive?
        # Con marca alterna (Yogurt oikos) se gasta primero esa.
        ingredient.consume!(amount, kind: "venta", order: self, order_item: item, user: user)
      end
    end
  end

  # Never blocks the sale: if anything goes wrong the item is marked "error"
  # and the order still completes.
  def consume_ingredients_for(item)
    result = Inventory::Deduction.for(item)
    apply_sale_amounts(item, result.amounts)
    item.update_column(:inventory_status, result.status)
  rescue StandardError => e
    Rails.logger.error("[inventario] pedido #{id} item #{item.id}: #{e.class}: #{e.message}")
    item.update_column(:inventory_status, "error")
  end

  # `prepared` of the item's pieces were already prepared (only the aderezo
  # goes out); the rest deduct the whole recipe.
  def consume_batch_ingredients_for(item, prepared)
    qty = item.quantity.to_i
    sale = Inventory::Deduction.for(item, only_slots: Production::SALE_SLOTS, options: false).amounts
    amounts = sale.dup
    fresh = qty - prepared
    if fresh.positive? && qty.positive?
      full = Inventory::Deduction.for(item).amounts
      full.each do |ing, amount|
        amounts[ing] = sale.fetch(ing, 0.to_d) + (amount.to_d - sale.fetch(ing, 0.to_d)) * fresh / qty
      end
    end
    apply_sale_amounts(item, amounts)
    item.update_column(:inventory_status, prepared.positive? ? "preparado" : "ok")
  rescue StandardError => e
    Rails.logger.error("[inventario] pedido #{id} item #{item.id}: #{e.class}: #{e.message}")
    item.update_column(:inventory_status, "error")
  end

  def ticket_photo_is_image
    return unless ticket_photo.attached?
    errors.add(:base, "La foto debe ser una imagen") unless ticket_photo.blob.content_type.to_s.start_with?("image/")
    errors.add(:base, "La foto pesa más de 15 MB") if ticket_photo.blob.byte_size > SupplierPayment::MAX_PHOTO
  end
end
