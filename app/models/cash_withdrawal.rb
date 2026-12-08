class CashWithdrawal < ApplicationRecord
  SOURCES = { "caja" => "Retiro de caja", "sobres" => "Sacado de los sobres" }.freeze

  belongs_to :user

  validates :amount, numericality: { greater_than: 0 }
  validates :source, inclusion: { in: SOURCES.keys }

  scope :recent, -> { order(created_at: :desc) }
  scope :today,  -> { where(created_at: Date.current.all_day) }
  scope :from_caja, -> { where(source: "caja") }

  def source_label = SOURCES[source] || source
end
