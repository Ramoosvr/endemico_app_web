# Separa la merma registrada en lo que de verdad fue: merma real, faltantes sin
# explicación, errores de registro y cortesías.
class MermaReal
  TOP = 6
  # El pan dulce se ve junto: por pieza se pierde de vista que es lo que más se tira.
  BREAD = /\A(pan dulce|dona |bisquet|mini chocolat)/i

  def initialize(range)
    @range = range
  end

  def mermas = @mermas ||= Merma.where(created_at: @range).includes(:ingredient).to_a
  def corrections
    @corrections ||= MermaCorrection.where(day: @range.begin.to_date..@range.end.to_date).includes(:ingredient).order(:day).to_a
  end

  def registered = mermas.sum(&:cost).to_d
  def by_verdict(key) = mermas.select { |m| m.verdict_key == key }
  def total(key) = by_verdict(key).sum(&:cost).to_d
  def corrected = corrections.sum(&:value).to_d
  def real = total("real") + corrected

  # [[nombre, pesos], …] de mayor a menor, con lo chico junto al final.
  def real_by_ingredient = grouped(by_verdict("real").map { |m| [ label(m.ingredient), m.cost ] } + corrections.map { |c| [ label(c.ingredient), c.value ] })
  def unexplained_by_ingredient = grouped(by_verdict("sin_explicar").map { |m| [ label(m.ingredient), m.cost ] })

  def sales = @sales ||= Order.where(status: "completed", created_at: @range).sum(:total).to_d
  def share = sales.positive? ? (real / sales * 100).round(1) : nil

  private

  def label(ing) = ing.renews? || ing.name.match?(BREAD) ? "Pan dulce y donas" : ing.name

  def grouped(pairs)
    rows = pairs.group_by(&:first).map { |name, l| [ name, l.sum(&:last).to_d ] }.reject { |_, v| v.round.zero? }.sort_by { |_, v| -v }
    return rows if rows.size <= TOP + 1
    rows.first(TOP) + [ [ "Todo lo demás", rows.drop(TOP).sum(&:last) ] ]
  end
end
