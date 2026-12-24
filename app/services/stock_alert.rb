# Slack alerts when stock crosses a line going down.
#
# Insumos: when one reaches its mínimo, ROZ adds it to the day's shopping
# list (one message edited in place) and replies once in its thread.
# list_payload (the table Insumo | Tienda | Hay | Mínimo | Pedir) is only
# used by the Ajustes test button.
# The ones that just crossed are marked 🆕. What ROZ already has as
# "pedido" is left out (one line says how many are on their way). Several crossings in one sale
# send a single list. Only crossing alerts: an insumo already at its mínimo
# does not trigger again until it is restocked above it and drops again.
#
# Lo que se prepara en la cafetería (aderezos y sándwiches preparados) no va
# en esa lista: lo avisa Chef en su propio canal, etiquetando a quienes están
# en turno según el checador (Attendance::OnShift).
# Batch products (Sandwich): when BATCH_LOW pieces are left, or none.
module StockAlert
  BATCH_LOW = 2
  MAX_ROWS = 40
  NO_STORE = %w[pendiente sin\ tienda - n/a].freeze
  PENDING = :stock_alert_pending
  PREP_PENDING = :stock_alert_prep_pending

  module_function

  def ingredient(ing, before, after)
    return unless after < before
    return unless crossed?(ing, before, after)

    if DailyStockReport.preparation_ids.include?(ing.id)
      # Al registrar una Preparación el stock pasa un instante por 0 (sobrante
      # a merma / ajuste) antes de sumar el lote nuevo. Remy solo avisa si con
      # el stock FINAL de la transacción de verdad se cruzó la línea.
      pending = (Thread.current[PREP_PENDING] ||= {})
      pending[ing.id] ||= before
      ActiveRecord.after_all_transactions_commit { flush_preparations }
      return
    end

    (Thread.current[PENDING] ||= Set.new) << ing.id
    ActiveRecord.after_all_transactions_commit { flush }
  end

  def crossed?(ing, before, after)
    min = ing.min_stock.to_d
    crossed_min = min.positive? && before > min && after <= min
    ran_out = before.positive? && after <= 0
    crossed_min || ran_out
  end

  # Chef's alerts for what is prepared in the café, judged on the stock after
  # the whole transaction (stock before it started vs stock now).
  def flush_preparations
    pending = Thread.current[PREP_PENDING]
    Thread.current[PREP_PENDING] = nil
    return if pending.blank?
    paused = Roz.paused_ids # pausado: por el momento no se prepara
    Ingredient.where(id: pending.keys).where.not(id: paused.to_a).find_each do |ing|
      before = pending[ing.id].to_d
      after = ing.stock.to_d
      next unless after < before && crossed?(ing, before, after)
      text = if after <= 0
        ":rotating_light: Se acabó *#{ing.name}*. Hay que prepararlo."
      else
        ":stew: Hay que preparar *#{ing.name}*: quedan #{DailyStockReport.qty(after, ing)} (mínimo #{DailyStockReport.qty(ing.min_stock, ing)})."
      end
      SlackNotifier.post_later(tag_shift(text), url: SlackNotifier.chef_url)
    end
  end

  # Sends one list for every insumo that crossed in this transaction.
  def flush
    ids = Thread.current[PENDING].to_a
    Thread.current[PENDING] = nil
    return if ids.empty?
    rows = list_rows(new_ids: ids)
    return if rows.nil?
    # Ya no se manda una tabla por cada aviso (era muy repetitivo): ROZ lo
    # agrega a la lista del día y avisa una sola vez en su hilo. Recibe TODA
    # la lista (también lo ya pedido) para saber qué sigue en su mínimo.
    Roz.track_alert(rows.map { |r| r[:ing].id })
  end

  # The insumos at their mínimo (plus any in new_ids that ran out without a
  # mínimo), sorted by tienda. nil when there is nothing to list.
  def list_rows(new_ids: [])
    new_ids = new_ids.to_set
    # Un insumo con marca alterna en stock (Yogurt oikos) no está en su mínimo.
    items = Ingredient.active.where("ingredients.min_stock > 0 AND ingredients.stock + #{Ingredient::ALTERNATES_STOCK_SQL} <= ingredients.min_stock").to_a
    # Lo que tiene mínimo 0 no se pide: no avisa aunque se acabe.
    prep = DailyStockReport.preparation_ids
    paused = Roz.paused_ids # por el momento ya no se piden
    items.reject! { |i| prep.include?(i.id) || paused.include?(i.id) }
    return nil if items.empty?

    daily = Inventory::Usage.daily(items.map(&:id))
    items = items.sort_by { |i| [ tienda(i) ? tienda(i).downcase : "~", i.name.downcase ] }
    items.map do |i|
      { ing: i, new: new_ids.include?(i.id), out: i.stock.to_d <= 0,
        tienda: tienda(i), pedir: pedir(i, per_day: daily[i.id].to_d) }
    end
  end

  # { text:, blocks: } for Slack: a title and a table
  # (Insumo | Tienda | Hay | Mínimo | Pedir). text is the plain version
  # (notification preview, and what is sent if Slack rejects the table).
  # Lo que alguien ya marcó como pedido en ROZ no sale en la tabla: solo una
  # línea "N ya pedidos, en espera de que lleguen". nil si no queda nada.
  def list_payload(new_ids: [], intro: nil, rows: nil)
    rows ||= list_rows(new_ids: new_ids)
    return nil if rows.nil?
    ordered = Roz.ordered_ids
    waiting = rows.count { |r| ordered.include?(r[:ing].id) }
    rows = rows.reject { |r| ordered.include?(r[:ing].id) }
    return nil if rows.empty?

    shown = rows.first(MAX_ROWS)
    title = ":warning: *Insumos en su mínimo* (#{rows.size})"
    header = %w[Insumo Tienda Hay Mínimo Pedir].map { |h| bold_cell(h) }
    table = [ header ] + shown.map do |r|
      i = r[:ing]
      name = i.name + (r[:new] ? " 🆕" : "") + (r[:out] ? " (se acabó)" : "")
      [ name_cell(name, bold: r[:new] || r[:out]), text_cell(r[:tienda] || "Sin tienda"),
        text_cell(DailyStockReport.qty(i.stock, i)), text_cell(DailyStockReport.qty(i.min_stock, i)),
        text_cell(r[:pedir] || "—") ]
    end

    blocks = []
    blocks << section(intro) if intro
    blocks << section(title)
    blocks << { type: "table", column_settings: [ { is_wrapped: true }, { is_wrapped: true },
                                                  { align: "right" }, { align: "right" }, { align: "right" } ],
                rows: table }
    notes = [ "🆕 = acaba de llegar a su mínimo", "Pedir = para #{Inventory::Usage.coverage_days} días" ]
    notes << "…y #{rows.size - MAX_ROWS} más en Métricas" if rows.size > MAX_ROWS
    waiting_note = "📦 #{waiting} ya #{waiting == 1 ? 'pedido' : 'pedidos'}, en espera de que #{waiting == 1 ? 'llegue' : 'lleguen'}" if waiting.positive?
    notes << waiting_note if waiting_note
    blocks << { type: "context", elements: [ { type: "mrkdwn", text: notes.join("  ·  ") } ] }

    lines = rows.map { |r| line_for(r) }
    lines << waiting_note if waiting_note
    text = ([ intro, title ].compact + lines).join("\n")
    { text: text, blocks: blocks }
  end

  # Plain text version of the list.
  def list_message(new_ids: [])
    list_payload(new_ids: new_ids)&.dig(:text)
  end

  # "- *Leche* 🆕 / Costco / hay 2 l · pedir 5 paquetes de 1 l"
  def line_for(r)
    i = r[:ing]
    name = "*#{i.name}*" + (r[:new] ? " 🆕" : "") + (r[:out] ? " (se acabó)" : "")
    pedir = r[:pedir] ? "pedir #{r[:pedir]}" : "quedan #{DailyStockReport.qty(i.stock, i)}"
    "- #{name} / #{r[:tienda] || 'sin tienda'} / hay #{DailyStockReport.qty(i.stock, i)} · #{pedir}"
  end

  # The store, or nil when there is none yet ("Pendiente" in the Matriz).
  def tienda(ing)
    t = ing.supplier.to_s.strip
    t.blank? || NO_STORE.include?(t.downcase) ? nil : t
  end

  # "240 pza", "3 paquetes de 8 pza", "5 paquetes de 1 l", "1.2 kg"; nil
  # when nothing is needed. A package of 1 of the same unit is not a package.
  def pedir(ing, per_day: nil)
    sug = Inventory::Usage.order_suggestion(ing, per_day: per_day)
    return nil if sug.nil?
    pkg_unit = ing.package_unit.presence || ing.unit
    single = sug[:packages] && ing.package_size.to_d == 1 &&
             (Matriz::Sync::UNIT_MAP[pkg_unit.to_s.strip.downcase] || pkg_unit) == ing.unit
    if sug[:packages] && !single
      # The package as written on the insumo ("1 l"), not converted ("1000 ml").
      size = ing.package_size.to_d.positive? ? "#{fmt(ing.package_size)} #{pkg_unit}" : "#{fmt(sug[:package])} #{ing.unit}"
      "#{sug[:packages]} #{sug[:packages] == 1 ? 'paquete' : 'paquetes'} de #{size}"
    else
      DailyStockReport.qty(sug[:quantity].to_d.ceil, ing)
    end
  end

  def section(text) = { type: "section", text: { type: "mrkdwn", text: text } }
  # Slack rechaza la tabla entera si una celda viene vacía: se usa "—".
  def text_cell(text) = { type: "raw_text", text: text.to_s.strip.presence || "—" }
  def bold_cell(text) = name_cell(text, bold: true)

  def name_cell(text, bold: false)
    el = { type: "text", text: text.to_s.strip.presence || "—" }
    el[:style] = { bold: true } if bold
    { type: "rich_text", elements: [ { type: "rich_text_section", elements: [ el ] } ] }
  end

  def product(product, before, after)
    return unless after < before
    text =
      if before.positive? && after <= 0
        ":rotating_light: Ya no hay *#{product.name}* preparados. Se harán al momento (descuenta toda la receta)."
      elsif before > BATCH_LOW && after <= BATCH_LOW
        ":warning: Quedan #{after} *#{product.name}* preparados. Hay que preparar más."
      end
    deliver(tag_shift(text), url: SlackNotifier.chef_url) if text
  end

  # Etiqueta a quienes están en turno para que lo preparen; si nadie ha checado, sale sin etiquetas.
  def tag_shift(text)
    [ text, shift_line ].compact.join("\n")
  end

  # "👉 @Carlos y @Perla: les toca prepararlo." o nil si nadie está en turno.
  def shift_line
    who = Attendance::OnShift.mentions
    "👉 #{who}: les toca prepararlo." if who
  end

  def deliver(text, url: SlackNotifier.webhook_url)
    ActiveRecord.after_all_transactions_commit { SlackNotifier.post_later(text, url: url) }
  end

  def fmt(n)
    n = n.to_d
    n == n.round ? n.to_i.to_s : n.round(2).to_s("F")
  end
end
