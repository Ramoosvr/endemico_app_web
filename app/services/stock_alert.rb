# Slack alerts when stock crosses a line going down:
# - an insumo drops below its mínimo, or runs out;
# - a batch product (Sandwich) drops to BATCH_LOW pieces, or runs out.
# Only the crossing alerts, so each insumo sends one message until it is
# restocked above the line again.
module StockAlert
  BATCH_LOW = 2

  module_function

  def ingredient(ing, before, after)
    return unless after < before
    min = ing.min_stock.to_d
    qty = "#{fmt(after)} #{ing.unit}"
    text =
      if before.positive? && after <= 0
        ":rotating_light: *#{ing.name}* se acabó (#{qty})."
      elsif min.positive? && before >= min && after < min
        ":warning: *#{ing.name}* está por acabarse: quedan #{qty} (mínimo #{fmt(min)} #{ing.unit})."
      end
    return unless text
    text += " Proveedor: #{ing.supplier}." if ing.supplier.present?
    deliver(text)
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
