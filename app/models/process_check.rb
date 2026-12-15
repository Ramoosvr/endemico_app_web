# Una tarea hecha (o con observación) en un día. Un registro por tarea y día.
class ProcessCheck < ApplicationRecord
  belongs_to :process_task
  belongs_to :user, optional: true
  # Foto de evidencia: obligatoria en las tareas de cerrar (ProcessTask#photo_required?).
  has_one_attached :photo

  validates :day, presence: true
  validates :process_task_id, uniqueness: { scope: :day }

  scope :done, -> { where.not(done_at: nil) }

  def done? = done_at.present?
end
