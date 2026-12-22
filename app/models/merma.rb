class Merma < ApplicationRecord
  belongs_to :ingredient
  belongs_to :user

  validates :amount, numericality: { greater_than: 0 }

  # Motivos que el barista elige al registrar merma a mano (Diego, 13 dic).
  # "Otro" pide escribir por qué.
  MANUAL_MOTIVES = [ "Caducado", "Pan de 2–3 días", "Se cayó o derramó", "Error al preparar", "Otro" ].freeze
  OTHER = "Otro".freeze
  # Motivos que ponen otras partes del POS (devoluciones, Preparación, conteos).
  AUTO_MOTIVES = [ "Devolución ya preparada", "Sobrante al preparar", "Regalado sin cobrar",
                   "Prueba o capacitación", "Diferencia de conteo", "No se sabe", "Sin motivo",
                   # Una merma que resultó no serlo (entrada falsa, conteo en otra unidad): queda en $0.
                   "No era merma" ].freeze
  MOTIVES = (MANUAL_MOTIVES + AUTO_MOTIVES).freeze
  # Motivo del conteo de Almacén → motivo de merma.
  COUNT_REASONS = { "Caducó o se echó a perder" => "Caducado", "No sé" => "No se sabe",
                    "Se contó mal antes" => "Diferencia de conteo" }.freeze

  # Qué fue de verdad (Diego, 22 dic). Real = se tiró, caducó o se desperdició, y
  # alguien lo registró en ese momento. Lo que sale de un conteo solo faltó: el
  # motivo se elige después y no prueba que se tirara. Un admin lo puede cambiar.
  VERDICTS = { "real" => "Merma real", "sin_explicar" => "Faltó al contar",
               "registro" => "Error de registro", "cortesia" => "Cortesía o devolución" }.freeze
  MOTIVE_VERDICTS = { "Diferencia de conteo" => "registro", "No era merma" => "registro",
                      "Regalado sin cobrar" => "cortesia", "Devolución ya preparada" => "cortesia",
                      "No se sabe" => "sin_explicar", "Sin motivo" => "sin_explicar" }.freeze
  belongs_to :verdict_by, class_name: "User", optional: true
  validates :verdict, inclusion: { in: VERDICTS.keys }, allow_nil: true

  def verdict_key
    verdict || MOTIVE_VERDICTS.fetch(motive) { from_count? ? "sin_explicar" : "real" }
  end

  def from_count? = reason.to_s.start_with?(StockCount::NOTE_PREFIX)

  before_validation -> { self.motive = self.class.infer_motive(reason) if motive.blank? }
  validates :motive, inclusion: { in: MOTIVES }

  # Set when the stock was already taken out (a refunded drink that had been
  # prepared): the merma is recorded for reports but stock is not touched again.
  attr_accessor :skip_stock

  before_create -> { self.value ||= (amount.to_d * ingredient.effective_unit_cost).round(2) }
  after_create :decrement_ingredient_stock, unless: :skip_stock

  scope :from_refunds, -> { where("reason LIKE 'Devolución pedido #%'") }

  # Value frozen when recorded; older mermas fall back to today's cost.
  def cost
    value || (amount.to_d * ingredient.effective_unit_cost).round(2)
  end

  # Saca el motivo del texto que dejó quien registró la merma. También lo usa
  # la migración para las mermas de antes.
  def self.infer_motive(reason)
    text = reason.to_s.strip
    return "Sin motivo" if text.blank?
    return "Devolución ya preparada" if text.start_with?("Devolución pedido #")
    return "Pan de 2–3 días" if text.start_with?("Pan anterior")
    return "Sobrante al preparar" if text.start_with?("Sobrante de ")
    if text.start_with?("Conteo de almacén")
      why = text.split("): ", 2).last.to_s.strip
      why = COUNT_REASONS.fetch(why, why)
      return MOTIVES.include?(why) ? why : "Otro"
    end
    first = text.split(":", 2).first.strip
    return first if MOTIVES.include?(first)
    case text
    when /caduc|venc|ech[oó] a perder|podri|agri[oa]/i then "Caducado"
    when /\bpan\b.*d[ií]as/i then "Pan de 2–3 días"
    when /cay|derram|tir[oó]|rompi/i then "Se cayó o derramó"
    when /error|mal prepar|quem|equivoc/i then "Error al preparar"
    else "Otro"
    end
  end

  def from_refund?
    reason.to_s.start_with?("Devolución pedido #")
  end

  private

  # PEPS: la merma vale lo que costaba el lote de donde salió.
  def decrement_ingredient_stock
    mv = ingredient.apply_movement!(-amount.to_d, kind: "merma", user: user, note: reason)
    update_column(:value, (amount.to_d * mv.unit_cost.to_d).round(2)) if mv.unit_cost.to_d.positive?
  end
end
