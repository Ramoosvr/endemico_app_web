# Slack alerts when stock crosses a line going down.
#
# Insumos: when one reaches its mínimo (or runs out), Slack gets the whole
# list of insumos at their mínimo right now, one line each:
#   - Leche entera 🆕 / se compra en Costco / pedir aproximadamente 5 paquetes de 1 l para esta semana
# The ones that just crossed are marked 🆕. Several crossings in one sale
# send a single list. Only crossing alerts: an insumo already at its mínimo
# does not trigger again until it is restocked above it and drops again.
#
# Batch products (Sandwich): when BATCH_LOW pieces are left, or none.
module StockAlert
  BATCH_LOW = 2
  PENDING = :stock_alert_pending

  module_function

  def ingredient(ing, before, after)
    return unless after < before
    min = ing.min_stock.to_d
    crossed_min = min.positive? && before > min && after <= min
    ran_out = before.positive? && after <= 0
    return unless crossed_min || ran_out

    (Thread.current[PENDING] ||= Set.new) << ing.id
    ActiveRecord.after_all_transactions_commit { flush }
  end

  # Sends one list for every insumo that crossed in this transaction.
  def flush
    ids = Thread.current[PENDING].to_a
    Thread.current[PENDING] = nil
    return if ids.empty?
    text = list_message(new_ids: ids)
    SlackNotifier.post_later(text) if text
  end

  # The list of insumos at their mínimo (plus any in new_ids that ran out
  # without a mínimo). nil when there is nothing to list.
  def list_message(new_ids: [])
    new_ids = new_ids.to_set
    items = Ingredient.active.where("min_stock > 0 AND stock <= min_stock").to_a
    items |= Ingredient.active.where(id: new_ids.to_a).where("stock <= 0").to_a
    return nil if items.empty?

    daily = Inventory::Usage.daily(items.map(&:id))
    items = items.sort_by { |i| [ i.supplier.to_s.strip.downcase.presence || "~", i.name.downcase ] }
    lines = items.map { |i| line_for(i, new: new_ids.include?(i.id), per_day: daily[i.id].to_d) }
    ([ ":warning: *Insumos en su mínimo* (#{items.size})" ] + lines).join("\n")
  end

  # "- *Leche* 🆕 / se compra en Costco / pedir aproximadamente 5 paquetes de 1 l para esta semana"
  def line_for(ing, new: false, per_day: nil)
    name = "*#{ing.name}*"
    name += " 🆕" if new
    name += " (se acabó)" if ing.stock.to_d <= 0
    tienda = ing.supplier.present? ? "se compra en #{ing.supplier.strip}" : "sin tienda asignada"
    sug = Inventory::Usage.order_suggestion(ing, per_day: per_day)
    pedir =
      if sug.nil?
        "quedan #{fmt(ing.stock)} #{ing.unit}"
      else
        qty = if sug[:packages]
          # The package as written on the insumo ("1 l"), not converted ("1000 ml").
          size = ing.package_size.to_d.positive? ? "#{fmt(ing.package_size)} #{ing.package_unit.presence || ing.unit}" : "#{fmt(sug[:package])} #{ing.unit}"
          "#{sug[:packages]} #{sug[:packages] == 1 ? 'paquete' : 'paquetes'} de #{size}"
        else
          "#{fmt(sug[:quantity])} #{ing.unit}"
        end
        "pedir aproximadamente #{qty} #{sug[:days] == 7 ? 'para esta semana' : "para #{sug[:days]} días"}"
      end
    "- #{name} / #{tienda} / #{pedir}"
  end

  def product(product, before, after)
    return unless after < before
    text =
      if before.positive? && after <= 0
        ":rotating_light: Ya no hay *#{product.name}* preparados. Se harán al momento (descuenta toda la receta)."
      elsif before > BATCH_LOW && after <= BATCH_LOW
        ":warning: Quedan #{after} *#{product.name}* preparados. Hay que preparar más."
      end
    deliver(text) if text
  end

  def deliver(text)
    ActiveRecord.after_all_transactions_commit { SlackNotifier.post_later(text) }
  end

  def fmt(n)
    n = n.to_d
    n == n.round ? n.to_i.to_s : n.round(2).to_s("F")
  end
end
