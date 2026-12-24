# Efectivo que entra a la caja sin ser venta (cambio, fondo extra…).
class CashDeposit < ApplicationRecord
  SOURCES = { "externo" => "Dinero externo", "sobres" => "De los sobres" }.freeze

  include DrawsFromEnvelopes

  belongs_to :user
  belongs_to :annulled_by_user, class_name: "User", optional: true

  validates :amount, numericality: { greater_than: 0 }
  validates :source, inclusion: { in: SOURCES.keys }

  scope :recent, -> { order(created_at: :desc) }
  scope :valid,  -> { where(annulled_at: nil) }

  def annulled? = annulled_at.present?
  def from_envelopes? = source == "sobres"
  def source_label = SOURCES[source] || source

  # Mistakes are annulled, not deleted: the money stops counting in caja.
  def annul!(by:, reason: nil)
    raise ArgumentError, "Esta entrada ya estaba anulada" if annulled?
    transaction do
      update!(annulled_at: Time.current, annulled_by_user: by, annul_reason: reason.to_s.strip.presence)
      release_envelopes!
    end
  end
end
