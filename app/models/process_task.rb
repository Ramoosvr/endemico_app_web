# Una tarea de un checklist de Procesos cafetería (p. ej. "Encender máquina de espresso").
class ProcessTask < ApplicationRecord
  # Checklists en el orden en que se muestran; cada turno tiene abrir y cerrar.
  CHECKLISTS = {
    "abrir_manana"  => { label: "Abrir mañana",  shift: "manana" },
    "cerrar_manana" => { label: "Cerrar mañana", shift: "manana" },
    "abrir_tarde"   => { label: "Abrir tarde",   shift: "tarde" },
    "cerrar_tarde"  => { label: "Cerrar tarde",  shift: "tarde" }
  }.freeze

  SHIFTS = { "manana" => "1er turno", "tarde" => "2º turno" }.freeze

  has_many :process_checks, dependent: :restrict_with_error

  normalizes :title, with: ->(t) { t.to_s.squish }

  validates :title, presence: true
  validates :checklist, inclusion: { in: CHECKLISTS.keys }

  scope :active,  -> { where(active: true) }
  scope :ordered, -> { order(:position, :id) }

  # En los cierres cada tarea se marca con foto; sin foto no cuenta como hecha.
  def photo_required? = checklist.to_s.start_with?("cerrar")

  def self.label_for(checklist) = CHECKLISTS.dig(checklist, :label)
  # Turno al que pertenece un checklist. El domingo hay un solo turno: todos son del "manana".
  def self.shift_for(checklist, day = Date.current)
    day&.sunday? ? "manana" : CHECKLISTS.dig(checklist, :shift)
  end

  # Nombre del turno para mostrar: el domingo es "Turno del domingo".
  def self.shift_name(shift, day)
    day&.sunday? ? "Turno del domingo" : SHIFTS[shift]
  end
  def self.checklists_for(shift) = CHECKLISTS.select { |_, v| v[:shift] == shift }.keys
end
