# Algo que se perdió (o sobró) y no quedó registrado como merma. Solo cuenta en
# "Merma real"; no toca el stock ni las mermas registradas.
class MermaCorrection < ApplicationRecord
  belongs_to :ingredient
  validates :day, :note, presence: true
  validates :value, numericality: true
end
