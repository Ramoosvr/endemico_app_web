# Paco: bot de pagos a proveedores (Ajustes → Slack → Paco, su propio webhook).
#   - Cada pago a proveedor: quién pagó, a quién, cuánto, cómo, a qué hora, en
#     qué se fue el dinero (las entradas de Llegó mercancía que cubre), si
#     cuadra, sobra o falta, y la foto del ticket.
#   - Conectado con ROZ: cuando ROZ manda la tabla de lo que llegó, debajo va
#     una línea por proveedor diciendo si ya se pagó y quién; y si llegó algo
#     sin pago, Paco avisa en ese momento que hay que pagarlo.
#   - Al guardar el cierre de caja, si sigue habiendo mercancía del turno sin
#     pago, lo recuerda una vez. Los proveedores "a crédito" no se recuerdan.
# Sin webhook propio, Paco manda por el de ROZ.
# Nunca frena una entrada, un pago ni un cierre: errores solo al log.
module PacoBot
  URL_KEY = "paco_webhook_url".freeze
  STATE_KEY = "paco_state".freeze

  module_function

  def own_url = SlackNotifier.own_url(URL_KEY)
  def url = own_url || SlackNotifier.roz_url
  def configured? = url.present?

  # ── Pagos ──

  # Después de registrar un pago (con sus entradas ya ligadas).
  def payment(payment, base_url:)
    return unless configured?
    p = payment_payload(payment, base_url: base_url)
    SlackNotifier.post_later(p[:text], blocks: p[:blocks], url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] payment #{e.class}: #{e.message}")
  end

  def payment_payload(payment, base_url:, title: nil)
    lines = []
    lines << title if title
    lines << "💸 *#{payment.user&.name || 'Alguien'}* pagó *#{money(payment.amount)}* a *#{payment.supplier}* · " \
             "#{payment.paid_with_label.sub(' (ventas de hoy)', '')} · #{clock(payment.created_at)}"
    lines << "📝 #{payment.description}" if payment.description.present? && payment.entradas.empty?
    lines << "Cubre: #{covers(payment)}" if payment.entradas.any?
    lines << cuadre(payment)
    photo = photo_url(payment, base_url)
    lines << "📷 <#{photo}|Ver foto del ticket>" if photo
    text = lines.join("\n")
    blocks = [ { type: "section", text: { type: "mrkdwn", text: text } } ]
    blocks << { type: "image", image_url: photo, alt_text: "Ticket de #{payment.supplier}" } if photo
    { text: text, blocks: blocks }
  end

  # Alguien corrigió qué entradas cubre un pago ("Ligar entradas").
  def relinked(payment, base_url:)
    return unless configured?
    p = payment_payload(payment, base_url: base_url, title: "🔗 *Se corrigió en qué se fue un pago*")
    SlackNotifier.post_later(p[:text], blocks: p[:blocks], url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] relinked #{e.class}: #{e.message}")
  end

  # Llegó mercancía y el barista dijo que ya estaba pagada con ese pago.
  def entradas_linked(entries, payment, ticket: nil, base_url: nil)
    return unless configured? && entries.any?
    items = entries.map { |e| "#{e.entrada_label} #{money(e.cost)}" }
    items << "#{ticket.extra_note} #{money(ticket.extra_cost)}" if ticket&.extra_cost.to_d.positive?
    items = items.join(" · ")
    text = "📦 Llegó lo que se pagó a *#{payment.supplier}*: #{items}" \
           " · pago de #{money(payment.amount)} de #{payment.user&.name || 'alguien'}\n#{cuadre(payment)}"
    photo = blob_url(ticket&.photo, base_url)
    text += "\n📷 <#{photo}|Ver foto del ticket>" if photo
    SlackNotifier.post_later(text, url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] entradas #{e.class}: #{e.message}")
  end

  # "4 pza Chocolatín $320 · 6 pza Concha $180"
  def covers(payment)
    items = payment.entradas.includes(:ingredient).sort_by(&:created_at).map { |e| "#{e.entrada_label} #{money(e.cost)}" }
    items += payment.arrival_tickets.select { |t| t.annulled_at.nil? && t.extra_cost.to_d.positive? }
                    .map { |t| "#{t.extra_note.presence || 'otros cargos'} #{money(t.extra_cost)}" }
    items.join(" · ")
  end

  def cuadre(payment)
    case payment.balance_status
    when :cuadra then "✅ Cuadra con lo que llegó (#{money(payment.entradas_total)})"
    when :sobra then "➕ Sobran #{money(payment.balance)}: se pagó más de lo que ha llegado (#{money(payment.entradas_total)})"
    when :falta then "⚠️ Faltan #{money(-payment.balance)}: lo que llegó suma #{money(payment.entradas_total)}"
    else "⏳ Todavía no llega nada ligado a este pago. Al registrar la mercancía de #{payment.supplier}, elige este pago en \"¿Ya se pagó?\"."
    end
  end

  # Link permanente (id firmado, difícil de adivinar) que abre la foto directo.
  def photo_url(payment, base_url) = blob_url(payment.photo, base_url)

  def blob_url(attachment, base_url)
    return nil unless attachment&.attached? && base_url.to_s.start_with?("http")
    Rails.application.routes.url_helpers.rails_blob_url(attachment, disposition: "inline", host: base_url)
  end

  # ── Conexión con ROZ ──

  # Entradas de esta vuelta de ROZ (desde since), por proveedor.
  def batch_groups(ingredient_ids, since:)
    InventoryMovement.live_entradas.where(ingredient_id: ingredient_ids, created_at: since..)
                     .where.not(supplier: [ nil, "" ]).includes(:ingredient, :user, supplier_payment: :user)
                     .order(:created_at).to_a.group_by(&:supplier_key)
  end

  # Una línea por proveedor para debajo de la tabla de ROZ.
  def roz_lines(ingredient_ids, since:)
    credit = SupplierPayment.credit_suppliers
    batch_groups(ingredient_ids, since: since).map do |key, group|
      name = group.first.supplier
      total = group.sum { |e| e.cost.to_d }
      payments = group.filter_map(&:supplier_payment).uniq
      unpaid = group.reject(&:supplier_payment)
      if unpaid.empty?
        p = payments.first
        status = payments.size == 1 ? { cuadra: "cuadra", sobra: "sobran #{money(p.balance)}", falta: "faltan #{money(-p.balance)}" }[p.balance_status] : nil
        who = payments.map { |x| "#{x.user&.name || 'alguien'} · #{money(x.amount)} #{short_how(x)}" }.join(" y ")
        "#{name}: ✅ pagado por #{who}#{status ? " · #{status}" : ''}"
      elsif credit.include?(key)
        "#{name}: 🧾 a crédito · #{money(total)} en entradas"
      elsif payments.any?
        "#{name}: ⚠️ #{money(unpaid.sum { |e| e.cost.to_d })} sin pago (lo demás lo pagó #{payments.map { |x| x.user&.name }.compact.uniq.join(', ')})"
      else
        "#{name}: ⏳ sin pago registrado · #{money(total)} en entradas"
      end
    end
  end

  # Justo después de la tabla de ROZ: si algo llegó sin pago, Paco avisa que hay que pagarlo.
  def arrivals_unpaid(ingredient_ids, since:)
    return unless configured?
    credit = SupplierPayment.credit_suppliers
    groups = batch_groups(ingredient_ids, since: since).reject { |key, _| credit.include?(key) }
                                                       .transform_values { |g| g.reject(&:supplier_payment) }
                                                       .reject { |_, g| g.empty? }
    return if groups.empty?
    mentions = Setting.get(:roz_mentions).to_s.strip
    lines = [ "💵 *Llegó mercancía que falta pagar* #{mentions}".strip ]
    lines += groups.values.map { |g| unpaid_line(g) }
    lines << "Cuando se pague, regístralo en *Pago a proveedores* y marca estas entradas."
    error = SlackNotifier.post(lines.join("\n"), url: url)
    Rails.logger.error("[paco] llegadas sin pago: #{error}") if error
  rescue StandardError => e
    Rails.logger.error("[paco] arrivals_unpaid #{e.class}: #{e.message}")
  end

  # "• Fresko $620 (Chocolatín, Concha) · registró Ana"
  def unpaid_line(group)
    total = group.sum { |e| e.cost.to_d }
    names = group.map { |e| e.ingredient.name }.uniq.join(", ")
    who = group.filter_map { |e| e.user&.name }.uniq.join(", ")
    "• *#{group.first.supplier}* #{money(total)} (#{names})#{who.present? ? " · registró #{who}" : ''}"
  end

  # ── Recordatorio al cierre ──

  # Entradas del turno sin pago, sin contar proveedores a crédito.
  def unpaid_in_shift(date, shift)
    credit = SupplierPayment.credit_suppliers
    InventoryMovement.unpaid_entradas.where(created_at: CashCount.payments_range(date, shift))
                     .includes(:ingredient, :user).order(:created_at)
                     .reject { |e| credit.include?(e.supplier_key) }
  end

  # Después de guardar un cierre de caja: una vez por turno.
  def cierre_saved(cash_count)
    return unless configured? && cash_count.kind == "cierre" && cash_count.shift.present?
    date = cash_count.created_at.to_date
    entries = unpaid_in_shift(date, cash_count.shift)
    return if entries.empty? || !mark_sent(date, cash_count.shift)
    SlackNotifier.post_later(cierre_text(entries, cash_count.shift), url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] cierre #{e.class}: #{e.message}")
  end

  def cierre_text(entries, shift)
    mentions = Setting.get(:roz_mentions).to_s.strip
    turno = shift == "manana" ? "mañana" : "tarde"
    lines = [ "🧾 *Cierre turno #{turno}: llegó mercancía sin pago registrado* #{mentions}".strip ]
    lines += entries.group_by(&:supplier_key).values.map { |g| unpaid_line(g) }
    lines << "Si ya se pagó, regístralo en *Pago a proveedores*. Si ese proveedor es a crédito, agrégalo en Ajustes → Slack → Paco."
    lines.join("\n")
  end

  # true solo la primera vez que se recuerda ese turno ese día.
  def mark_sent(date, shift)
    Setting.transaction do
      rec = Setting.lock.find_or_create_by!(key: STATE_KEY) { |s| s.value = "{}" }
      st = (JSON.parse(rec.value.presence || "{}") rescue {})
      sent = st.is_a?(Hash) ? Array(st[date.iso8601]) : []
      next false if sent.include?(shift)

      rec.update!(value: { date.iso8601 => sent + [ shift ] }.to_json)
      true
    end
  end

  def test_text
    "✅ Paco conectado. Aquí avisaré cada pago a proveedores, en qué se fue el dinero, si cuadra con lo que llegó y lo que falta pagar."
  end

  def short_how(payment)
    { "sobres" => "sobres", "efectivo" => "efectivo", "transferencia" => "transferencia", "tarjeta" => "tarjeta" }[payment.paid_with] || ""
  end

  def clock(time)
    t = time.in_time_zone
    "#{t.strftime('%-l:%M')} #{t.hour < 12 ? 'am' : 'pm'}"
  end

  def money(x)
    d = x.to_d
    "$" + ActiveSupport::NumberHelper.number_to_delimited(d == d.round ? d.to_i.to_s : format("%.2f", d))
  end
end
