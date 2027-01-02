# Paco: bot de pagos a proveedores (Ajustes → Slack → Paco, su propio webhook).
#   - Cada pago a proveedor: quién pagó, a quién, cuánto, cómo, a qué hora, en
#     qué se fue el dinero (las entradas de Llegó mercancía que cubre), si
#     cuadra, sobra o falta, y la foto del ticket.
#   - Conectado con ROZ: cuando ROZ manda la tabla de lo que llegó, debajo va
#     una línea por proveedor diciendo si ya se pagó y quién; y si llegó algo
#     sin pago, Paco avisa en ese momento que hay que pagarlo.
#   - Al guardar el cierre de caja, si sigue habiendo mercancía del turno sin
#     pago, lo recuerda una vez.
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
    SlackNotifier.post_later(p[:text], blocks: p[:blocks], retry_blocks: p[:retry_blocks], url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] payment #{e.class}: #{e.message}")
  end

  # Encabezado, tabla de lo que cubre el pago (insumo · cantidad · costo),
  # total pagado, si cuadra y la foto del ticket visible en el mensaje.
  def payment_payload(payment, base_url:, title: nil)
    how = payment.paid_with_label.sub(" (ventas de hoy)", "")
    head = "💸 *Pago a #{payment.supplier}* · #{money(payment.amount)}"
    who = "Pagó *#{payment.user&.name || 'alguien'}* · #{how} · #{clock(payment.created_at)}"
    who += "\n💲 #{payment.usd_label}" if payment.usd?
    who += "\n✉️ Sobre #{payment.envelope_codes}" if payment.envelope_codes.present?
    rows = cover_rows(payment)
    blocks = []
    blocks << StockAlert.section(title) if title
    blocks << StockAlert.section("#{head}\n#{who}")
    if rows.any?
      # Total = lo que llegó; "Pagado" solo si es distinto (sobra o falta).
      paid = payment.amount.to_d == payment.entradas_total.to_d ? nil : money(payment.amount)
      blocks << table(rows, total: [ "Total", money(payment.entradas_total) ], paid: paid)
    elsif payment.description.present?
      blocks << StockAlert.section("📝 #{payment.description}")
    end
    blocks << StockAlert.section(cuadre(payment))
    photo = photo_url(payment, base_url)
    lines = [ title, head, who ].compact
    lines += rows.map { |r| text_row(r) }
    lines << "📝 #{payment.description}" if rows.empty? && payment.description.present?
    lines << cuadre(payment)
    lines << "📷 <#{photo}|Ver foto del ticket>" if photo
    { text: lines.join("\n"),
      blocks: blocks + photo_blocks(photo, payment.supplier, image: slack_image_url(payment.photo, base_url)),
      retry_blocks: blocks + link_blocks(photo) }
  end

  # [insumo, cantidad, costo] de cada entrada ligada, más otros cargos del ticket.
  def cover_rows(payment)
    return payment.consignment_cut.rows.map { |name, qty, amount| [ name, qty, money(amount) ] } if payment.consignment_cut
    rows = payment.entradas.includes(:ingredient).sort_by(&:created_at).map { |e| entrada_row(e) }
    rows + payment.arrival_tickets.select { |t| t.annulled_at.nil? && t.extra_cost.to_d.positive? }
                  .map { |t| [ t.extra_note.presence || "Otros cargos", "—", money(t.extra_cost) ] } +
      payment.returns.includes(:ingredient).map { |r| [ "↩️ Se regresó #{r.ingredient.name}", "#{r.quantity} #{r.ingredient.unit}", "−#{money(r.value)}" ] }
  end

  # Cantidad legible: 36000 ml → 36 l, 2720 g → 2.7 kg.
  def entrada_row(e)
    [ e.ingredient.name, DailyStockReport.qty(e.quantity, e.ingredient), money(e.cost) ]
  end

  # Renglón del texto de respaldo (si Slack no acepta la tabla).
  def text_row(r) = "• #{r[0]} · #{r[1]} · #{r[2]}"

  # Tabla de Slack: Insumo | Cantidad | Importe, con renglones de total en negritas.
  def table(rows, total: nil, paid: nil, header: %w[Insumo Cantidad Importe])
    t = [ header.map { |h| StockAlert.bold_cell(h) } ]
    t += rows.map { |r| [ StockAlert.name_cell(r[0]), StockAlert.text_cell(r[1]), StockAlert.text_cell(r[2]) ] }
    t << [ StockAlert.bold_cell(total[0]), StockAlert.text_cell(""), StockAlert.bold_cell(total[1]) ] if total
    t << [ StockAlert.bold_cell("Pagado"), StockAlert.text_cell(""), StockAlert.bold_cell(paid) ] if paid
    { type: "table", column_settings: [ { is_wrapped: true }, { align: "right" }, { align: "right" } ], rows: t }
  end

  # La foto se ve en el mensaje (versión ligera, para que Slack la acepte);
  # abajo, el link para abrir la original en grande.
  def photo_blocks(photo, supplier, image: nil)
    return [] unless photo
    [ { type: "image", image_url: image || photo, alt_text: "Ticket de #{supplier}" } ] + link_blocks(photo)
  end

  def link_blocks(photo)
    return [] unless photo
    [ { type: "context", elements: [ { type: "mrkdwn", text: "📷 <#{photo}|Ver foto del ticket en grande>" } ] } ]
  end

  # Las fotos del iPad pesan varios MB y Slack rechaza el mensaje entero si no
  # puede bajar la imagen: le mandamos una copia JPG de máx. 1200 px.
  def slack_image_url(attachment, base_url)
    return nil unless attachment&.attached? && base_url.to_s.start_with?("http") && attachment.variable?
    Rails.application.routes.url_helpers.rails_representation_url(
      attachment.variant(resize_to_limit: [ 1200, 1200 ], format: :jpeg, saver: { quality: 80 }),
      disposition: "inline", host: base_url
    )
  rescue StandardError => e
    Rails.logger.error("[paco] foto ligera #{e.class}: #{e.message}")
    nil
  end

  # Alguien corrigió qué entradas cubre un pago ("Ligar entradas").
  # Un admin anuló un pago.
  def annulled(payment, base_url: nil)
    return if url.blank?
    text = +"🚫 *Pago anulado*: $#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', payment.amount))} a #{payment.supplier} (#{payment.paid_with_label.downcase}), del #{payment.created_at.in_time_zone.strftime('%d/%m %H:%M')}"
    text << "\nAnuló #{payment.annulled_by_user&.name || 'admin'} · Motivo: #{payment.annul_reason}"
    text << "\nLo que cubría vuelve a quedar sin pagar."
    text << " <#{base_url}/deudas|Ver deudas>" if base_url.present?
    SlackNotifier.post_later(text, url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] annulled #{e.class}: #{e.message}")
  end

  # Un proveedor nos regresó dinero.
  def refunded(refund, base_url: nil)
    return if url.blank?
    p = refund.supplier_payment
    m = ->(x) { "$#{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', x.to_d))}" }
    text = +"↩️ *Devolución de #{p.supplier}*: nos regresó #{m.(refund.amount)} · #{refund.returned_to_label}"
    text << "\nDel pago de #{m.(p.amount)} del #{p.created_at.in_time_zone.strftime('%d/%m')} (#{p.paid_with_label.downcase}) · Motivo: #{refund.reason}"
    text << "\nRegistró #{refund.user&.name || 'alguien'}"
    SlackNotifier.post_later(text, url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] refunded #{e.class}: #{e.message}")
  end

  def relinked(payment, base_url:)
    return unless configured?
    p = payment_payload(payment, base_url: base_url, title: "🔗 *Se corrigió en qué se fue un pago*")
    SlackNotifier.post_later(p[:text], blocks: p[:blocks], retry_blocks: p[:retry_blocks], url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] relinked #{e.class}: #{e.message}")
  end

  # Llegó mercancía y el barista dijo que ya estaba pagada con ese pago.
  def entradas_linked(entries, payment, ticket: nil, base_url: nil)
    return unless configured? && entries.any?
    rows = entries.map { |e| entrada_row(e) }
    rows << [ ticket.extra_note.presence || "Otros cargos", "—", money(ticket.extra_cost) ] if ticket&.extra_cost.to_d.positive?
    head = "📦 *Llegó lo que ya se había pagado a #{payment.supplier}*"
    who = "Pago de #{money(payment.amount)} que hizo *#{payment.user&.name || 'alguien'}* · registró #{entries.first.user&.name || 'alguien'}"
    photo = blob_url(ticket&.photo, base_url)
    sum = entries.sum { |e| e.cost.to_d } + (ticket&.extra_cost.to_d.positive? ? ticket.extra_cost.to_d : 0)
    total = rows.size > 1 ? [ "Total", money(sum) ] : nil
    base = [ StockAlert.section("#{head}\n#{who}"), table(rows, total: total), StockAlert.section(cuadre(payment)) ]
    blocks = base + photo_blocks(photo, payment.supplier, image: slack_image_url(ticket&.photo, base_url))
    text = ([ head, who ] + rows.map { |r| text_row(r) } + [ cuadre(payment) ]).join("\n")
    SlackNotifier.post_later(text, blocks: blocks, retry_blocks: base + link_blocks(photo), url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] entradas #{e.class}: #{e.message}")
  end

  # Proveedor por adelantado con abono (ej. hielo: se abonan $1,000 y cada
  # entrega se descuenta): avisa cuánto queda y cuándo hay que volver a abonar.
  LOW_ABONO = 0.25

  def cuadre(payment)
    return abono_line(payment) if SupplierTerms.adelantado?(payment.supplier) && payment.balance_status != :sin_entradas

    return "📦 Corte a consigna: se pagó solo lo vendido." if payment.consignment_cut && payment.balance_status == :cuadra

    case payment.balance_status
    when :cuadra then "✅ Cuadra con lo que llegó (#{money(payment.entradas_total)})"
    when :sobra then "➕ Sobran #{money(payment.balance)}: se pagó más de lo que ha llegado (#{money(payment.entradas_total)})"
    when :falta then "⚠️ Faltan #{money(-payment.balance)}: lo que llegó suma #{money(payment.entradas_total)}"
    else "⏳ Pagado por adelantado: todavía no llega nada. Cuando llegue lo de #{payment.supplier}, en Nuevo ticket va a salir como *ya pagado* para que no se le pague otra vez."
    end
  end

  def abono_line(payment)
    left = payment.balance
    mentions = Setting.get("roz_mentions").to_s.strip
    if left <= SupplierPayment::TOLERANCE
      falta = left.negative? ? " (faltan #{money(-left)} de esta entrega)" : ""
      "⚠️ *Se acabó el abono con #{payment.supplier}*#{falta}. Hay que volver a abonar. #{mentions}".strip
    elsif left < payment.amount.to_d * LOW_ABONO
      "💳 Quedan *#{money(left)}* del abono con #{payment.supplier}. ⚠️ Ya casi se acaba: hay que volver a abonar. #{mentions}".strip
    else
      "💳 Quedan *#{money(left)}* del abono de #{money(payment.amount)} con #{payment.supplier}."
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
    batch_groups(ingredient_ids, since: since).map do |_key, group|
      name = group.first.supplier
      total = group.sum { |e| e.cost.to_d }
      payments = group.filter_map(&:supplier_payment).uniq
      unpaid = group.reject(&:supplier_payment)
      if unpaid.any? && SupplierTerms.consigna?(name)
        "#{name}: 📦 a consigna · se paga lo vendido el #{SupplierTerms.day_name(name)}"
      elsif unpaid.empty?
        p = payments.first
        status = payments.size == 1 ? { cuadra: "cuadra", sobra: "sobran #{money(p.balance)}", falta: "faltan #{money(-p.balance)}" }[p.balance_status] : nil
        who = payments.map { |x| "#{x.user&.name || 'alguien'} · #{money(x.amount)} #{short_how(x)}" }.join(" y ")
        "#{name}: ✅ pagado por #{who}#{status ? " · #{status}" : ''}"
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
    groups = batch_groups(ingredient_ids, since: since).transform_values { |g| g.reject(&:supplier_payment) }
                                                       .reject { |k, g| g.empty? || SupplierTerms.consigna?(k) }
    return if groups.empty?
    mentions = Setting.get(:roz_mentions).to_s.strip
    p = unpaid_payload("💵 *Llegó mercancía que falta pagar* #{mentions}".strip, groups.values,
                       "Cuando se pague, regístralo en *Pago a proveedores* y marca estas entradas.")
    error = SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], url: url)
    Rails.logger.error("[paco] llegadas sin pago: #{error}") if error
  rescue StandardError => e
    Rails.logger.error("[paco] arrivals_unpaid #{e.class}: #{e.message}")
  end

  # Tabla: Proveedor | Qué llegó | Falta pagar, con el total abajo.
  def unpaid_payload(title, groups, footer)
    rows = groups.map do |g|
      names = g.map(&:entrada_label).uniq.join(", ")
      who = g.filter_map { |e| e.user&.name }.uniq.join(", ")
      [ g.first.supplier, names, money(g.sum { |e| e.cost.to_d }), who ]
    end
    total = groups.sum { |g| g.sum { |e| e.cost.to_d } }
    t = [ [ "Proveedor", "Qué llegó", "Falta pagar" ].map { |h| StockAlert.bold_cell(h) } ]
    t += rows.map { |r| [ StockAlert.name_cell(r[0], bold: true), StockAlert.text_cell(r[1]), StockAlert.text_cell(r[2]) ] }
    t << [ StockAlert.bold_cell("Total"), StockAlert.text_cell(""), StockAlert.bold_cell(money(total)) ] if rows.size > 1
    who = rows.map { |r| r[3] }.reject(&:blank?).uniq.join(", ")
    notes = [ who.present? ? "Registró: #{who}" : nil, footer ].compact.join("  ·  ")
    blocks = [ StockAlert.section(title),
               { type: "table", column_settings: [ { is_wrapped: true }, { is_wrapped: true }, { align: "right" } ], rows: t },
               { type: "context", elements: [ { type: "mrkdwn", text: notes } ] } ]
    text = ([ title ] + rows.map { |r| "• *#{r[0]}* #{r[2]} (#{r[1]})#{r[3].present? ? " · registró #{r[3]}" : ''}" } + [ footer ]).join("\n")
    { text: text, blocks: blocks }
  end

  # ── Recordatorio al cierre ──

  # Entradas sin pago desde el cierre anterior (o de hoy, si no hay).
  def unpaid_since(from)
    InventoryMovement.unpaid_entradas.where(created_at: (from || Time.current.beginning_of_day)..)
                     .includes(:ingredient, :user).order(:created_at).reject { |e| SupplierTerms.consigna?(e.supplier) }
  end

  # Después de guardar un cierre de caja: una vez por turno.
  def cierre_saved(cash_count)
    return unless configured? && cash_count.kind == "cierre" && cash_count.shift.present?
    date = cash_count.created_at.to_date
    entries = unpaid_since(cash_count.counted_from)
    return if entries.empty? || !mark_sent(date, cash_count.shift)
    p = cierre_payload(entries, cash_count.shift)
    SlackNotifier.post_later(p[:text], blocks: p[:blocks], url: url)
  rescue StandardError => e
    Rails.logger.error("[paco] cierre #{e.class}: #{e.message}")
  end

  def cierre_payload(entries, shift)
    mentions = Setting.get(:roz_mentions).to_s.strip
    turno = shift == "manana" ? "mañana" : "tarde"
    unpaid_payload("🧾 *Cierre turno #{turno}: mercancía sin pago registrado* #{mentions}".strip,
                   entries.group_by(&:supplier_key).values,
                   "Si ya se pagó, regístralo en *Pago a proveedores*.")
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
    { "sobres" => "sobres", "efectivo" => "efectivo", "dolares" => "dólares", "dolares_sobres" => "dólares de sobres", "transferencia" => "transferencia", "tarjeta" => "tarjeta" }[payment.paid_with] || ""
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
