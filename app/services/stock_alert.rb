# Slack alerts when stock crosses a line going down:
# - an insumo reaches its mínimo, or runs out: says which tienda it comes
#   from and how much to order (Inventory::Usage);
# - a batch product (Sandwich) drops to BATCH_LOW pieces, or runs out.
# Only the crossing alerts, so each insumo sends one message until it is
# restocked above the line again.
module StockAlert
  BATCH_LOW = 2

  module_function

  def ingredient(ing, before, after)
    return unless after < before
    min = ing.min_stock.to_d
    headline =
      if before.positive? && after <= 0
        ":rotating_light: *#{ing.name}* se acabó (#{fmt(after)} #{ing.unit})."
      elsif min.positive? && before > min && after <= min
        ":warning: *#{ing.name}* llegó a su mínimo: quedan #{fmt(after)} #{ing.unit} (mínimo #{fmt(min)} #{ing.unit})."
      end
    return unless headline
    deliver(([ headline ] + detail_lines(ing, after)).join("\n"))
  end

  # "Tienda: …" and "Hay que pedir: …" for an insumo at `stock`.
  def detail_lines(ing, stock)
    lines = [ "Tienda: #{ing.supplier.presence || 'sin tienda asignada (ponla en Stock → Editar)'}" ]
    sug = Inventory::Usage.order_suggestion(ing, stock: stock)
    if sug
      qty = "#{fmt(sug[:quantity])} #{ing.unit}"
      qty += " (#{sug[:packages]} #{sug[:packages] == 1 ? 'paquete' : 'paquetes'} de #{fmt(sug[:package])} #{ing.unit})" if sug[:packages]
      use = sug[:per_day].positive? ? "se usan ~#{fmt(sug[:per_day])} #{ing.unit} al día" : "aún sin historial de consumo"
      lines << "Hay que pedir un estimado de #{qty}: alcanza para #{sug[:days]} días (#{use})."
    end
    lines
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
