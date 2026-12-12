# Face ID / huella del celular de una barista (passkey WebAuthn). Con ella checa entrada y salida.
class BaristaPasskey < ApplicationRecord
  belongs_to :barista
  has_many :attendance_punches, dependent: :nullify

  validates :external_id, presence: true, uniqueness: true
  validates :public_key, presence: true
end
