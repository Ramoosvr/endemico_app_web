module SalesReport
  # Versión corta del reporte para el canal privado de Slack (#reportes-utilidad):
  # tabla de resumen, lo más vendido, la revisión del POS y el link al Doc.
  module SlackMessage
    module_function

    def url = SlackNotifier.own_url("reportes_webhook_url")

    def deliver(report, doc_link: nil)
      return nil if url.blank?
      text, blocks = build(report, doc_link: doc_link)
      image = image_blocks(report, text, doc_link)
      if image
        error = SlackNotifier.post(text, url: url, blocks: image)
        return nil if error.nil?
        Rails.logger.error("[reporte] Slack no aceptó la imagen, mando la versión en texto: #{error}")
      end
      SlackNotifier.post_with_fallback(text, blocks: blocks, url: url)
    end

    # Liga pública de la app (Slack baja la imagen de aquí).
    def base_url = Setting.get("public_base_url").to_s.chomp("/")

    # El tablero como imagen (tarjetas, gráfica, tabla, top y revisión).
    # Se guarda como archivo del POS con liga firmada, igual que las fotos
    # de tickets de Paco. nil si no se pudo dibujar: entonces va en texto.
    def image_blocks(report, text, doc_link)
      return nil unless base_url.start_with?("https://")
      png = Chart.png(report)
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(png), content_type: "image/png",
                                                    filename: "#{report[:title].parameterize}.png")
      image_url = Rails.application.routes.url_helpers.rails_blob_url(blob, disposition: "inline", host: base_url)
      blocks = [ { type: "image", image_url: image_url, alt_text: text.truncate(1900) } ]
      merma = merma_line(report[:numbers])
      blocks << context(merma) if merma
      blocks << context("<#{doc_link}|Reporte completo en Drive>") if doc_link
      blocks
    rescue StandardError => e
      Rails.logger.error("[reporte] no se pudo dibujar la imagen: #{e.class}: #{e.message}")
      nil
    end

    def build(report, doc_link: nil)
      b = Builder.new
      n = report[:numbers]
      prev = report[:prev]
      week = report[:kind] == :week
      title = week ? "📊 *Resumen de la semana* (#{Builder.long_date(report[:date])} a #{Builder.long_date(report[:date] + 6)})" : "📊 *Reporte del #{Builder.long_date(report[:date])}*"
      prev_label = week ? "Sem. pasada" : "#{Builder::DAYS[(report[:date] - 7).wday].capitalize} pasado"
      change = ->(a, c) { x = b.pct_change(a, c); x.nil? ? "—" : "#{x >= 0 ? '+' : ''}#{x}%" }
      rows = [
        [ "", week ? "Semana" : "Hoy", prev_label, "Cambio" ],
        [ "Ventas", b.money(n[:revenue]), b.money(prev[:revenue]), change.(n[:revenue], prev[:revenue]) ],
        [ "Utilidad bruta", b.money(n[:profit]), b.money(prev[:profit]), change.(n[:profit], prev[:profit]) ],
        [ "Margen", n[:margin] ? "#{n[:margin]}%" : "—", prev[:margin] ? "#{prev[:margin]}%" : "—", "" ],
        [ "Tickets", n[:orders].to_s, prev[:orders].to_s, change.(n[:orders], prev[:orders]) ],
        [ "Ticket prom.", b.money(n[:ticket]), b.money(prev[:ticket]), change.(n[:ticket], prev[:ticket]) ]
      ].map { |r| r.map { |c| StockAlert.text_cell(c.presence || "—") } }

      bad = report[:checks].reject(&:ok)
      health = if bad.empty?
        "✅ *Revisión del POS:* todo en orden"
      else
        "⚠️ *Revisión del POS:* #{bad.size} punto(s)\n" + bad.map { |c| "• #{c.title}#{": #{c.details.first(3).join('; ')}" if c.details.any?}" }.join("\n")
      end
      top = n[:top_sellers].map { |r| "#{r[:name]} (#{r[:qty]}) #{b.money(r[:income])}" }.join(" · ")
      pay = n[:by_payment].map { |k, v| "#{Numbers::PAYMENT_LABELS[k] || k} #{b.money(v)}" }.join(" · ")

      blocks = [ section(title),
                 { type: "table", column_settings: [ { is_wrapped: true }, { align: "right" }, { align: "right" }, { align: "right" } ], rows: rows } ]
      if week && report[:days]
        best = report[:days].max_by { |_, x| x[:revenue] }
        lines = report[:days].map { |d, x| "#{Builder::DAYS[d.wday].capitalize} #{d.day}: #{b.money(x[:revenue])} · #{x[:orders]} tickets · utilidad #{b.money(x[:profit])}" }
        lines << "🏆 Mejor día: #{Builder::DAYS[best[0].wday]} #{best[0].day}" if best && best[1][:revenue].positive?
        blocks << section("*Día por día*\n" + lines.join("\n"))
      end
      blocks << section("*Pagos:* #{pay}") if pay.present?
      blocks << section("*Lo más vendido:* #{top}") if top.present?
      merma = merma_line(n)
      blocks << section(merma) if merma
      blocks << section(health)
      blocks << context("Utilidad bruta = venta − insumos (Matriz) − cortesías − merma. Sin renta, sueldos ni Clip.#{"  ·  <#{doc_link}|Reporte completo en Drive>" if doc_link}")

      text = "#{title.delete('*')}: ventas #{b.money(n[:revenue])}, utilidad #{b.money(n[:profit])}#{" (#{n[:margin]}%)" if n[:margin]}"
      [ text, blocks ]
    end

    # "🗑️ Merma $320: Caducado $210 · Pan de 2–3 días $110"
    def merma_line(n)
      by = n[:merma_by_motive].to_h
      return nil if by.empty?
      b = Builder.new
      "🗑️ *Merma #{b.money(n[:merma])}:* " + by.map { |k, v| "#{k} #{b.money(v)}" }.join(" · ")
    end

    def section(text) = { type: "section", text: { type: "mrkdwn", text: text.to_s.truncate(2900) } }
    def context(text) = { type: "context", elements: [ { type: "mrkdwn", text: text } ] }
  end
end
