# Todo lo que sale de los sobres dice de qué sobres salió y cuánto de cada uno
# (Diego 23 dic). El modelo define from_envelopes?.
module DrawsFromEnvelopes
  extend ActiveSupport::Concern

  included do
    has_many :envelope_draws, as: :drawable, dependent: :restrict_with_error
    validate :envelopes_cover_amount, on: :create, if: :from_envelopes?
    after_create :draw_from_envelopes, if: :from_envelopes?
  end

  # Del formulario: { "108" => "619.00" } (id del corte => cuánto salió)
  def envelope_picks=(hash)
    @envelope_picks = hash.to_h.filter_map { |id, v| [ id.to_i, v.to_s.delete(",").to_d.round(2) ] if v.to_s.delete(",").to_d.nonzero? }.to_h
  end

  def envelope_picks = @envelope_picks || {}

  def picked_envelopes
    @picked_envelopes ||= CashCount.open_envelopes.index_by(&:id).slice(*envelope_picks.keys)
  end

  # "2312-M-K7XM $619.00 + 2212-T-93FC $200.00"
  def envelope_codes
    envelope_draws.select(&:live?).map { |d| "#{d.code} $#{format('%.2f', d.amount)}" }.join(" + ")
  end

  def release_envelopes!
    envelope_draws.live.update_all(released_at: Time.current, updated_at: Time.current)
    envelope_draws.reset
  end

  private

  def envelopes_cover_amount
    return if amount.to_d <= 0
    if envelope_picks.empty?
      errors.add(:base, "Elige de qué sobre se sacó el dinero (el código que está escrito en el sobre)")
      return
    end
    errors.add(:base, "Uno de los sobres ya no tiene dinero o no existe: vuelve a elegir") if picked_envelopes.size != envelope_picks.size
    errors.add(:base, "Revisa cuánto salió de cada sobre") if envelope_picks.values.any?(&:negative?)
    picked_envelopes.each do |id, c|
      next if envelope_picks[id] <= c.envelope_balance
      errors.add(:base, "En el sobre #{c.code} solo hay $#{format('%.2f', c.envelope_balance)}")
    end
    sum = envelope_picks.values.sum(0.to_d)
    return if sum == amount.to_d.round(2)
    errors.add(:base, "Lo que salió de los sobres suma $#{format('%.2f', sum)} y tiene que ser $#{format('%.2f', amount)}")
  end

  def draw_from_envelopes
    envelope_picks.each { |id, v| envelope_draws.create!(cash_count: picked_envelopes.fetch(id), amount: v) }
  end
end
