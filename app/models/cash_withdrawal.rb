class CashWithdrawal < ApplicationRecord
  SOURCES = { "caja" => "Retiro de caja", "sobres" => "Sacado de los sobres" }.freeze

  include DrawsFromEnvelopes

  belongs_to :user
  belongs_to :annulled_by_user, class_name: "User", optional: true

  validates :amount, numericality: { greater_than: 0 }
  validates :source, inclusion: { in: SOURCES.keys }

  scope :recent, -> { order(created_at: :desc) }
  scope :today,  -> { where(created_at: Date.current.all_day) }
  scope :valid,  -> { where(annulled_at: nil) }
  scope :from_caja, -> { where(source: "caja") }

  def source_label = SOURCES[source] || source
  def annulled? = annulled_at.present?
  def from_envelopes? = source == "sobres"

  # Mistakes are annulled, not deleted: the money goes back to where it was.
  def annul!(by:, reason: nil)
    raise ArgumentError, "Este retiro ya estaba anulado" if annulled?
    transaction do
      update!(annulled_at: Time.current, annulled_by_user: by, annul_reason: reason.to_s.strip.presence)
      release_envelopes!
    end
  end
end
