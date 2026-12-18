module Attendance
  # Junta entradas y salidas en turnos trabajados (entrada → salida) por barista y día.
  class WeekReport
    Stint = Struct.new(:shift, :entrada, :salida, keyword_init: true) do
      def hours = salida && entrada ? ((salida - entrada) / 3600.0) : nil
      def open? = salida.nil?
    end

    attr_reader :days, :baristas

    def initialize(days)
      @days = days
      punches = AttendancePunch.includes(:barista).where(day: days).chronological.to_a
      @baristas = (Barista.ordered.to_a | punches.map(&:barista)).select { |b| b.active? || punches.any? { |p| p.barista_id == b.id } }
      @stints = Hash.new { |h, k| h[k] = [] }
      punches.group_by { |p| [ p.barista_id, p.day ] }.each do |key, list|
        @stints[key] = pair(list)
      end
    end

    def stints(barista, day) = @stints[[ barista.id, day ]]

    # Día sin checadas: :descanso si era su día libre (Ajustes › Baristas), :sin_checar si le tocaba
    # trabajar (solo días ya pasados y desde que empezó a usar el checador), nil si no aplica.
    def absence(barista, day)
      return nil if stints(barista, day).any?
      return :descanso if barista.rests_on?(day)
      first = first_punch_day(barista)
      :sin_checar if barista.active? && first && day >= first && day < Date.current
    end

    def absences(barista)
      days.count { |d| absence(barista, d) == :sin_checar }
    end

    def total_hours(barista)
      days.sum { |d| stints(barista, d).sum { |s| s.hours.to_f } }
    end

    def missing_exits(barista)
      days.sum { |d| stints(barista, d).count(&:open?) }
    end

    private

    def first_punch_day(barista)
      @first_punch ||= AttendancePunch.group(:barista_id).minimum(:day)
      @first_punch[barista.id]
    end

    def pair(list)
      out = []
      list.each do |p|
        if p.kind == "entrada"
          out << Stint.new(shift: p.shift, entrada: p.punched_at)
        elsif out.last&.open?
          out.last.salida = p.punched_at
        else
          out << Stint.new(shift: p.shift, entrada: nil, salida: p.punched_at)
        end
      end
      out
    end
  end
end
