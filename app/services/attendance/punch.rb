module Attendance
  # Registra la checada de una barista: si tiene una entrada abierta hoy es salida; si no, entrada.
  # La primera entrada de un turno deja a esa barista como responsable del turno.
  class Punch
    Result = Struct.new(:punch, :lead_assigned, keyword_init: true)
    # Evita que un doble toque registre entrada y salida casi al mismo tiempo.
    MIN_GAP = 2.minutes

    class TooSoon < StandardError; end

    def self.call(barista:, passkey: nil, at: Time.current)
      new(barista, passkey, at).call
    end

    def initialize(barista, passkey, at)
      @barista = barista
      @passkey = passkey
      @at = at
      @day = at.to_date
    end

    def call
      AttendancePunch.transaction do
        last = AttendancePunch.where(barista: @barista).order(:punched_at).last
        raise TooSoon if last && last.punched_at > @at - MIN_GAP

        open_entry = Punch.open_entry(@barista, @day)
        kind  = open_entry ? "salida" : "entrada"
        shift = open_entry ? open_entry.shift : AttendancePunch.shift_for(@at)

        punch = AttendancePunch.create!(barista: @barista, barista_passkey: @passkey,
                                        kind: kind, shift: shift, day: @day, punched_at: @at)
        lead = kind == "entrada" && assign_lead(shift)
        Result.new(punch: punch, lead_assigned: lead)
      end
    end

    # La última checada del día es una entrada sin salida.
    def self.open_entry(barista, day)
      last = AttendancePunch.where(barista: barista, day: day).order(:punched_at).last
      last if last&.kind == "entrada"
    end

    private

    def assign_lead(shift)
      return false if ShiftLead.exists?(day: @day, shift: shift)
      ShiftLead.create!(day: @day, shift: shift, barista: @barista)
      true
    end
  end
end
