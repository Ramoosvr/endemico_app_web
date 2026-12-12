# Las baristas que eligen su nombre al pedir cortesías. Se editan en Ajustes.
class Barista < ApplicationRecord
  # Rails pluraliza "barista" como "barista"; la tabla es "baristas".
  self.table_name = "baristas"

  has_many :orders, dependent: :restrict_with_error

  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, presence: true, uniqueness: { case_sensitive: false }

  scope :active,  -> { where(active: true) }
  scope :ordered, -> { order(:position, :name) }
end
