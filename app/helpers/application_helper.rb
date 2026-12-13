module ApplicationHelper
  # "Baristas" section: the same POS, charged at what each product costs us.
  # Extras and options are free there; sizes take their own cost.
  def staff_mode?
    @staff == true
  end

  def pos_base_price(product)
    staff_mode? ? product.cost.to_d : product.price.to_d
  end

  def pos_extra(amount)
    staff_mode? ? 0.to_d : amount.to_d
  end

  # Price difference of a size: for a barista, what that size costs us
  # minus the product's cost (12 oz $21.21 vs 16 oz $22.60).
  def pos_size_extra(product, choice)
    staff_mode? ? OptionChoice.staff_size_delta(product, choice) : choice.extra_price.to_d
  end

  # Llegó mercancía: si la entrada ya se pagó y quién la pagó (bot Paco).
  def entrada_payment_label(entry, annulled = false)
    return "—" if annulled || entry.cost.nil?
    if (p = entry.supplier_payment)
      "✅ #{p.user&.name || 'pagado'}"
    elsif SupplierPayment.credit?(entry.supplier)
      "🧾 A crédito"
    else
      "⚠️ Sin pago"
    end
  end

  # "✅ cuadra", "➕ sobran $50.00", "⚠️ faltan $120.00", "Sin entradas".
  def payment_balance_label(payment)
    case payment.balance_status
    when :cuadra then "✅ Cuadra"
    when :sobra then "➕ Pagado de más $#{number_with_delimiter(format('%.2f', payment.balance))}"
    when :falta then "⚠️ Falta pagar $#{number_with_delimiter(format('%.2f', -payment.balance))}"
    else "Sin entradas"
    end
  end
end
