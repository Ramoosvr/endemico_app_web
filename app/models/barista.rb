# Las baristas que eligen su nombre al pedir cortesías. Se editan en Ajustes.
class Barista < ApplicationRecord
  # Rails pluraliza "barista" como "barista"; la tabla es "baristas".
  self.table_name = "baristas"

  has_many :orders, dependent: :restrict_with_error
  has_many :passkeys, class_name: "BaristaPasskey", dependent: :destroy
  has_many :attendance_punches, dependent: :restrict_with_error

  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, presence: true, uniqueness: { case_sensitive: false }

  scope :active,  -> { where(active: true) }
  scope :ordered, -> { order(:position, :name) }

  # Identificador para WebAuthn: aleatorio y estable, nunca el id de la tabla.
  def webauthn_handle!
    update!(webauthn_id: WebAuthn.generate_user_id) if webauthn_id.blank?
    webauthn_id
  end
end
