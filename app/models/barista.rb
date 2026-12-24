# Las baristas que eligen su nombre al pedir cortesías. Se editan en Ajustes.
class Barista < ApplicationRecord
  # Rails pluraliza "barista" como "barista"; la tabla es "baristas".
  self.table_name = "baristas"

  has_many :orders, dependent: :restrict_with_error
  has_many :passkeys, class_name: "BaristaPasskey", dependent: :destroy
  has_many :attendance_punches, dependent: :restrict_with_error

  normalizes :name, with: ->(name) { name.to_s.squish }

  # Acepta el ID solo o pegado como mención (<@U0123ABC>).
  normalizes :slack_user_id, with: ->(id) { id.to_s.delete("<@>").strip.upcase.presence }

  validates :slack_user_id, format: { with: /\A[UW][A-Z0-9]{6,}\z/, message: "no es un ID de Slack (empieza con U)" }, allow_nil: true
  validates :name, presence: true, uniqueness: { case_sensitive: false }

  scope :active,  -> { where(active: true) }
  scope :ordered, -> { order(:position, :name) }

  # Días de la semana en el orden de Ajustes (lunes primero). wday: 0 = domingo ... 6 = sábado.
  WEEK = [ [ 1, "L", "lunes" ], [ 2, "M", "martes" ], [ 3, "M", "miércoles" ], [ 4, "J", "jueves" ],
           [ 5, "V", "viernes" ], [ 6, "S", "sábado" ], [ 0, "D", "domingo" ] ].freeze

  # Días de descanso (rest_days = "0,5" → [0, 5]).
  def rest_wdays = rest_days.to_s.split(",").filter_map { |d| Integer(d, exception: false) }.select { |d| d.between?(0, 6) }.uniq

  def rests_on?(day) = rest_wdays.include?(day.wday)

  # Prende o apaga un día de descanso desde Ajustes.
  def toggle_rest_day!(wday)
    days = rest_wdays
    days = days.include?(wday) ? days - [ wday ] : days + [ wday ]
    update!(rest_days: days.sort.join(","))
  end

  def rest_label
    names = WEEK.filter_map { |wday, _, name| name if rest_wdays.include?(wday) }
    names.empty? ? nil : names.to_sentence(two_words_connector: " y ", last_word_connector: " y ")
  end

  # Identificador para WebAuthn: aleatorio y estable, nunca el id de la tabla.
  def webauthn_handle!
    update!(webauthn_id: WebAuthn.generate_user_id) if webauthn_id.blank?
    webauthn_id
  end
end
