module SalesReport
  # Guarda el reporte diario (y el domingo el semanal) como Google Doc en la
  # carpeta "Reportes Endémico" del Drive de Diego.
  #
  # Sale solo al guardar el corte de salida del turno de la tarde. Si a la
  # hora de respaldo (23:00) nadie hizo ese corte, sale de todos modos.
  # Nunca bloquea el corte: corre en otro hilo y cualquier error se guarda
  # en Ajustes para verlo.
  module Sender
    module_function

    SENT_KEY = "sales_report_sent_on".freeze
    RESULT_KEY = "sales_report_result".freeze
    FOLDER_KEY = "sales_report_drive_folder_id".freeze
    FOLDER_NAME = "Reportes Endémico".freeze
    DOC_MIME = "application/vnd.google-apps.document".freeze

    def enabled? = Setting.get("sales_report_enabled")
    def fallback_hour = Setting.get("sales_report_fallback_hour").to_i.clamp(0, 23)

    # Cierres antes de esta hora no cuentan como "el de la noche": a mediodía
    # a veces se guarda el cierre de la mañana como "tarde" (después de las 14:00).
    NIGHT_FROM_HOUR = 17

    # Lo llama CashCount al guardar un cierre.
    def after_cierre(cash_count)
      return unless enabled? && cash_count.kind == "cierre"
      return if cash_count.created_at.in_time_zone.hour < NIGHT_FROM_HOUR
      run_async { deliver_once(cash_count.created_at.in_time_zone.to_date, reason: "corte #{cash_count.code}") }
    end

    # Lo llama el scheduler cada minuto (DailyStockReport.tick).
    def tick(now: Time.zone.now)
      return unless enabled? && now.hour >= fallback_hour
      deliver_once(now.to_date, reason: "sin corte de la tarde a las #{fallback_hour}:00")
    end

    def run_async(&block)
      return block.call if Rails.env.test?
      Thread.new do
        Rails.application.executor.wrap(&block)
      rescue StandardError => e
        Rails.logger.error("[reporte] #{e.class}: #{e.message}")
      end
    end

    # Una sola vez por día, aunque haya dos cierres o el respaldo de las 23:00.
    def deliver_once(date, reason:)
      Setting.find_or_create_by!(key: SENT_KEY) { |s| s.value = "" }
      claimed = Setting.where(key: SENT_KEY).where("value IS NULL OR value <> ?", date.iso8601)
                       .update_all(value: date.iso8601, updated_at: Time.current)
      return unless claimed == 1
      result = deliver(date, reason: reason)
      # Si Google o Slack fallaron por algo pasajero, se reintenta en el
      # siguiente minuto del scheduler (Slack no se repite si ya llegó).
      Setting.where(key: SENT_KEY).update_all(value: "") if result[:retry] || result[:error].to_s.include?("Slack:")
      result
    end

    # Arma los reportes de ese día, los guarda en Drive y los manda al canal
    # privado de Slack. Regresa { day:, week:, slack:, error: }; error solo
    # cuando falló algo que vale la pena reintentar.
    def deliver(date, reason: "manual", force_slack: false)
      reports = [ Builder.day(date) ]
      reports << Builder.week(date) if date.sunday?
      links = {}
      errors = []
      retry_later = false
      reports.each do |r|
        begin
          links[r[:kind]] = upload(r[:title], r[:html])
        rescue Drive::Uploader::NotConnected, Drive::Uploader::MissingCredentials => e
          errors << "Drive: #{e.message}"
        rescue StandardError => e
          errors << "Drive: #{e.class}: #{e.message}".truncate(300)
          retry_later = true
        end
      end
      slack = deliver_slack(date, reports, links, force: force_slack)
      errors << "Slack: #{slack}" if slack.is_a?(String)
      error = errors.uniq.presence&.join(" · ")
      Rails.logger.error("[reporte] #{date}: #{error}") if error
      result = { at: Time.current.iso8601, date: date.iso8601, reason: reason, error: error, retry: retry_later,
                 slack: slack == true }.merge(links)
      Setting.set(RESULT_KEY, result.to_json)
      result
    end

    SLACK_SENT_KEY = "sales_report_slack_sent_on".freeze

    # true si se mandó, nil si no hay canal o ya se había mandado, o el error.
    def deliver_slack(date, reports, links, force: false)
      return nil if SlackMessage.url.blank?
      return nil if !force && Setting.find_by(key: SLACK_SENT_KEY)&.value == date.iso8601
      reports.each do |r|
        err = SlackMessage.deliver(r, doc_link: links[r[:kind]])
        return err if err
      end
      Setting.set(SLACK_SENT_KEY, date.iso8601)
      true
    end

    def last_result
      raw = Setting.find_by(key: RESULT_KEY)&.value
      raw.present? ? JSON.parse(raw) : nil
    rescue JSON::ParserError
      nil
    end

    # Admin cuya cuenta de Google se usa (la que conectó "Conectar Google").
    def google_user
      id = Setting.get("sales_report_google_user_id").presence
      user = User.find_by(id: id) if id
      user || User.admins.where.not(google_refresh_token: [ nil, "" ]).order(google_token_expires_at: :desc).first
    end

    # Sube el HTML como Google Doc. Si ya hay un Doc con ese nombre en la
    # carpeta (se volvió a generar), lo reemplaza en vez de duplicarlo.
    def upload(title, html)
      user = google_user
      raise Drive::Uploader::NotConnected, "Ningún admin ha conectado Google (botón \"Conectar Google\" en Corte)" unless user
      drive = Drive::Uploader.new(user).service
      folder = folder_id(drive)
      existing = drive.list_files(q: "name = '#{title.gsub("'", "\\\\'")}' and '#{folder}' in parents and trashed = false",
                                  fields: "files(id)").files.first
      io = StringIO.new(html)
      file = if existing
        drive.update_file(existing.id, Google::Apis::DriveV3::File.new(name: title),
                          upload_source: io, content_type: "text/html", fields: "id, web_view_link")
      else
        drive.create_file(Google::Apis::DriveV3::File.new(name: title, mime_type: DOC_MIME, parents: [ folder ]),
                          upload_source: io, content_type: "text/html", fields: "id, web_view_link")
      end
      file.web_view_link
    end

    # Carpeta creada por el POS (con drive.file solo ve lo que él creó).
    def folder_id(drive)
      id = Setting.find_by(key: FOLDER_KEY)&.value.presence
      if id
        begin
          f = drive.get_file(id, fields: "id, trashed")
          return id unless f.trashed
        rescue Google::Apis::ClientError
          nil
        end
      end
      folder = drive.create_file(Google::Apis::DriveV3::File.new(name: FOLDER_NAME, mime_type: "application/vnd.google-apps.folder"),
                                 fields: "id")
      Setting.set(FOLDER_KEY, folder.id)
      folder.id
    end
  end
end
