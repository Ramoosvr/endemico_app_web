# Pan dulce por tipo en unas fechas: cuántos llegaron, se vendieron y se tiraron.
class BreadSales
  Row = Struct.new(:name, :arrived, :sold, :thrown, keyword_init: true) do
    def any? = [ arrived, sold, thrown ].any?(&:positive?)
  end

  # real: el MermaReal de las mismas fechas; de ahí sale lo tirado.
  def initialize(real)
    @real = real
    @range = real.first.in_time_zone.beginning_of_day..real.last.in_time_zone.end_of_day
  end

  def rows
    @rows ||= begin
      breads = Ingredient.where(unit: "pza").select { |i| i.renews? || (i.name.match?(MermaReal::BREAD) && !i.name.match?(/\Apan dulce/i)) }
      moves = InventoryMovement.where(ingredient_id: breads.map(&:id)).order(:id).group_by(&:ingredient_id)
      thrown = @real.real_entries.group_by(&:name)
      breads.map { |i| row(i, moves.fetch(i.id, []), thrown.fetch(i.name, [])) }.select(&:any?).sort_by { |r| [ -r.thrown, r.name ] }
    end
  end

  private

  def row(ingredient, moves, thrown)
    inside = moves.select { |m| @range.cover?(m.created_at) }
    Row.new(name: ingredient.name, thrown: thrown.sum { |e| e.quantity.to_d }.to_i,
            arrived: inside.select { |m| arrival?(m, moves.first) }.sum(&:quantity).to_i,
            sold: -inside.select { |m| m.kind.in?(%w[venta devolucion]) }.sum(&:quantity).to_i)
  end

  # Las piezas con que empezó cada pan se capturaron como conteo, no como entrada.
  def arrival?(move, first)
    return true if move.kind == "compra"
    move.kind == "ajuste" && move.quantity.positive? &&
      (move.created_at.to_date == first.created_at.to_date || move.note.to_s.include?("Llegó y no se registró"))
  end
end
