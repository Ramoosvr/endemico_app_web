# Responsable de un turno (mañana o tarde) en un día. Vale para abrir y cerrar.
class ShiftLead < ApplicationRecord
  belongs_to :barista
  belongs_to :user, optional: true

  validates :day, presence: true
  validates :shift, inclusion: { in: ProcessTask::SHIFTS.keys }, uniqueness: { scope: :day }
end
