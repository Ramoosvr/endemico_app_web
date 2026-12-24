module Attendance
  # Quiénes están trabajando en este momento: checaron entrada hoy y todavía no checan salida.
  # Si los turnos se enciman, salen las de los dos.
  module OnShift
    # A veces se les olvida checar salida: después de estas horas ya no cuenta como en turno.
    MAX_HOURS = 11

    module_function

    def baristas(now = Time.current)
      last = AttendancePunch.includes(:barista).where(day: now.to_date, punched_at: ..now)
                            .chronological.index_by(&:barista_id).values
      last.select { |p| p.kind == "entrada" && p.punched_at > now - MAX_HOURS.hours && p.barista.active }
          .map(&:barista)
    end

    # "<@U1>, <@U2> y *Perla*" (sin Slack ligado sale solo el nombre); nil si no hay nadie.
    # Un aviso nunca debe tronar una venta: si algo falla, sale sin etiquetas.
    def mentions(now = Time.current)
      baristas(now).map { |b| b.slack_user_id.present? ? "<@#{b.slack_user_id}>" : "*#{b.name}*" }
                   .to_sentence(two_words_connector: " y ", last_word_connector: " y ").presence
    rescue StandardError => e
      Rails.logger.error("[remy] etiquetas: #{e.class}: #{e.message}")
      nil
    end
  end
end
