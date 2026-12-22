# Algo que se perdió (o se registró de más) y no se ve en las mermas. Solo cambia
# las cuentas de la pantalla de Merma; no toca el stock ni las mermas registradas.
class MermaCorrection < ApplicationRecord
  belongs_to :ingredient
  validates :day, :note, presence: true
  validates :value, numericality: true
  validates :verdict, inclusion: { in: Merma::VERDICTS.keys }
end
