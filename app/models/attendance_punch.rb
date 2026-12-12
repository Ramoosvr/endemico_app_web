# Una checada de entrada o salida de una barista, confirmada con el Face ID de su celular.
class AttendancePunch < ApplicationRecord
  KINDS = %w[entrada salida].freeze

  belongs_to :barista
  belongs_to :barista_passkey, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :shift, inclusion: { in: ProcessTask::SHIFTS.keys }
  validates :day, :punched_at, presence: true

  scope :chronological, -> { order(:punched_at) }

  # Turno según la hora de entrada: antes de la hora de corte (Ajustes) es mañana.
  # Horario de cada turno según Ajustes: { start: "06:00", end: "14:00" }.
  def self.schedule(shift)
    prefix = shift == "manana" ? "shift_morning" : "shift_afternoon"
    { start: Setting.get("#{prefix}_start"), end: Setting.get("#{prefix}_end") }
  end

  # Hora oficial de entrada del turno ese día (Time en zona de Mazatlán).
  def self.scheduled_start(shift, day)
    h, m = schedule(shift)[:start].to_s.split(":").map(&:to_i)
    Time.zone.local(day.year, day.month, day.day, h.to_i, m.to_i)
  end

  # Minutos tarde (0 si llegó a tiempo o dentro de la tolerancia).
  def self.late_minutes(shift, entrada)
    return 0 if entrada.nil?
    late = ((entrada - scheduled_start(shift, entrada.to_date)) / 60).floor
    late > Setting.get(:late_tolerance_minutes).to_i ? late : 0
  end

  def self.shift_for(time)
    time.hour < Setting.get(:shift_cutoff_hour).to_i ? "manana" : "tarde"
  end
end
