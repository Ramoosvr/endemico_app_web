class SettingsController < ApplicationController
  require_section :ajustes

  def index
    @settings = Setting.all_with_defaults
    @baristas = Barista.ordered.includes(:passkeys).to_a
    terms = SupplierTerms.all
    names = SupplierPayment.supplier_suggestions
    names += terms.values.map { |t| t["name"] }.reject { |n| names.any? { |x| SupplierPayment.normalize(x) == SupplierPayment.normalize(n) } }
    @supplier_terms = names.sort_by { |n| [ SupplierTerms.type(n) == "momento" ? 1 : 0, SupplierPayment.normalize(n) ] }
                           .map { |n| { name: n }.merge(SupplierTerms.for(n)) }
  end

  def update
    raw = params.fetch(:settings, {})
    submitted = raw.permit(*Setting::DEFAULTS.keys).to_h
    submitted.each do |key, value|
      next unless Setting::DEFAULTS.key?(key)
      Setting.set(key, value)
    end
    # Forma de pago de cada proveedor (tarjeta del Buró de Crédito).
    if params[:supplier_terms].present?
      rows = params[:supplier_terms].to_unsafe_h.values.map { |r| { name: r["name"], type: r["type"], day: r["day"] } }
      SupplierTerms.save!(rows)
    end
    return redirect_to(ajustes_path, notice: "Ajustes guardados.") if params[:probar].blank?

    # "Guardar y probar": guarda y manda el aviso de prueba en un solo clic.
    error, ok =
      case params[:probar]
      when "minimos" then send_slack_test
      when "roz" then send_roz_test
      when "checador" then send_checador_test
      when "procesos" then send_procesos_test
      when "paco" then send_paco_test
      when "buro" then send_buro_test
      when "minigeorge" then send_minigeorge_test(:manana)
      when "minigeorge_tarde" then send_minigeorge_test(:tarde)
      when "reportes" then send_reportes_test
      else send_daily_report_test(params[:probar] == "tarde")
      end
    if error
      redirect_to ajustes_path(anchor: "slack"), alert: "Guardado, pero no se pudo mandar a Slack: #{error}"
    else
      redirect_to ajustes_path(anchor: "slack"), notice: "Guardado. #{ok}"
    end
  end

  # Sends a test message plus the insumos already below their mínimo.
  def slack_test
    error, ok = send_slack_test
    redirect_to ajustes_path(anchor: "slack"), **(error ? { alert: "No se pudo mandar a Slack: #{error}" } : { notice: ok })
  end

  # Sends today's stock estimate now (the same message that goes out each morning).
  def daily_report_test
    error, ok = send_daily_report_test(params[:turno] == "tarde")
    redirect_to ajustes_path(anchor: "slack"), **(error ? { alert: "No se pudo mandar a Slack: #{error}" } : { notice: ok })
  end

  private

  # [error, mensaje de éxito]
  # Manda el reporte de hoy hasta ahorita al canal privado (no marca el día
  # como enviado: en la noche sale el completo).
  def send_reportes_test
    url = SalesReport::SlackMessage.url
    return [ "Falta el link del webhook de reportes", nil ] if url.blank?
    report = SalesReport::Builder.day(Time.zone.today)
    text, blocks = SalesReport::SlackMessage.build(report)
    image = SalesReport::SlackMessage.image_blocks(report, text, nil)
    error = image && SlackNotifier.post("Prueba · #{text}", url: url, blocks: image)
    error = SlackNotifier.post_with_fallback("Prueba · #{text}", blocks: blocks, url: url) if image.nil? || error
    [ error, "Mandé el reporte de hoy (hasta ahorita) al canal de reportes." ]
  end

  def send_slack_test
    intro = ":white_check_mark: Endémico POS conectado. Aquí llegarán los avisos de stock."
    payload = StockAlert.list_payload(intro: intro)
    error =
      if payload
        SlackNotifier.post_with_fallback(payload[:text], blocks: payload[:blocks])
      else
        SlackNotifier.post("#{intro}\n\nAhorita ningún insumo está en su mínimo.")
      end
    [ error, "Mensaje de prueba enviado a Slack: revisa el canal." ]
  end

  # Paco: el último pago registrado, como lo manda al registrarlo.
  def send_paco_test
    url = PacoBot.url
    return [ "falta pegar el link del webhook de Paco o el de ROZ", nil ] if url.blank?
    last = SupplierPayment.live.recent.first
    error =
      if last
        p = PacoBot.payment_payload(last, base_url: request.base_url, title: PacoBot.test_text + "\nAsí se ve un pago (el último registrado):")
        SlackNotifier.post_with_fallback(p[:text], blocks: p[:blocks], retry_blocks: p[:retry_blocks], url: url)
      else
        SlackNotifier.post(PacoBot.test_text, url: url)
      end
    [ error, "Prueba de Paco enviada a Slack: revisa el canal." ]
  end

  # Buró de Crédito: el resumen de deudas de hoy (no marca el día como enviado).
  def send_buro_test
    url = BuroCredito.url
    return [ "falta pegar el link del webhook del Buró de Crédito o el de Paco", nil ] if url.blank?
    [ SlackNotifier.post("Prueba · #{BuroCredito.daily_text}", url: url), "Prueba del Buró de Crédito enviada a Slack: revisa el canal." ]
  end

  # MiniGeorge: el estimado de hoy ahorita (no marca el turno como enviado).
  def send_minigeorge_test(shift)
    error = MiniGeorge.deliver(shift: shift, title_prefix: "Prueba de MiniGeorge")
    [ error, "Prueba de MiniGeorge (#{shift == :tarde ? 'tarde' : 'mañana'}) enviada a Slack: revisa el canal." ]
  end

  # ROZ: lo que llegó hoy (Llegó mercancía), como lo manda después de cada vuelta.
  def send_roz_test
    intro = ":white_check_mark: ROZ conectado. Aquí confirmaré lo que llega y lo que falta comprar."
    rows = InventoryMovement.where(kind: "compra", created_at: Time.zone.today.all_day).where("quantity > 0")
                            .group(:ingredient_id).sum(:quantity)
                            .map { |id, q| { "id" => id, "pedido" => "", "llego" => q.to_s } }
    payload = Roz.arrivals_payload(rows, intro: intro, since: Time.zone.today.beginning_of_day)
    url = SlackNotifier.roz_url
    error = payload ? SlackNotifier.post_with_fallback(payload[:text], blocks: payload[:blocks], url: url) : SlackNotifier.post("#{intro}\n\nHoy todavía no llega mercancía.", url: url)
    [ error, "Prueba de ROZ enviada a Slack: revisa el canal." ]
  end

  def send_checador_test
    return [ "falta pegar el link del webhook de Vision", nil ] unless ChecadorBot.configured?
    [ SlackNotifier.post(ChecadorBot.test_text, url: ChecadorBot.url), "Prueba de Vision enviada a Slack: revisa el canal." ]
  end

  def send_procesos_test
    url = ChecadorBot.procesos_own_url
    return [ "falta pegar el link del webhook para #procesos", nil ] if url.nil?
    [ SlackNotifier.post(ChecadorBot.procesos_test_text, url: url), "Prueba de Vision enviada a #procesos: revisa el canal." ]
  end

  def send_daily_report_test(tarde)
    error = DailyStockReport.deliver(shift: tarde ? :tarde : :manana)
    [ error, "Chef: qué preparar #{tarde ? 'en la tarde' : 'hoy'} enviado a Slack: revisa el canal." ]
  end
end
