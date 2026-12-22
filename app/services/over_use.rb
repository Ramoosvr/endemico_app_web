# Lo que se usó de más al preparar (Diego, 22 dic): no se tiró, pero la receta pide
# 200 ml y salieron 280. Entre dos conteos de verdad de un insumo se compara lo que
# descontaron las recetas con lo que de verdad salió. Es un promedio por insumo:
# no dice qué bebida ni qué barista.
class OverUse
  # Menos que esto es lo normal al servir y al contar.
  MIN_RATIO = 0.10
  # Si faltó más que lo que piden las recetas, no fue por servir: se contó mal.
  MAX_RATIO = 1.0
  # Con menos porciones el promedio no dice nada.
  MIN_PORTIONS = 10
  # Conteos hechos fuera de Procesos › Almacén que también dejan el stock en lo real.
  COUNT_NOTES = [ "Conteo real domingo%", "Conteo capturado en el POS%" ].freeze
  # Si sobra entera es porque se cobró entera y se sirvió deslactosada: ese sobrante
  # se le resta a la deslactosada, no se sirvió de más.
  SWAPS = { "LEC-02" => "LEC-01" }.freeze
  USE_KINDS = %w[venta devolucion devolucion_merma produccion].freeze

  Row = Struct.new(:name, :unit, :recipe, :extra, :total, :value, :drink, :spans, :swapped, keyword_init: true) do
    def actual = recipe + extra
    def each = drink ? "bebida" : "porción"
  end
  # Un tramo entre dos conteos: "17–19 dic".
  Span = Struct.new(:from, :to, :recipe, :extra, :total, keyword_init: true) do
    def actual = recipe + extra
  end
  Count = Struct.new(:at, :diff, :merma_id, keyword_init: true)

  # range: fechas del periodo. Cada tramo cuenta en el día del conteo que lo cierra.
  def initialize(range)
    @range = range
  end

  def rows = measured.map(&:first).sort_by { |r| -r.value }
  def total = rows.sum(0.to_d, &:value)
  # Las mermas de conteo que ya se explican aquí: no se repiten en "Faltó al contar".
  def merma_ids = @merma_ids ||= measured.flat_map { |m| m[1] }.to_set
  # Lo mismo con las correcciones a mano del día en que cierra un tramo ya medido.
  def explains?(ingredient_id, day) = explained.include?([ ingredient_id, day ])

  private

  def explained = @explained ||= measured.flat_map(&:last).to_set
  def measured = @measured ||= ingredients.filter_map { |i| measure(i) }

  # Solo lo que se mide al servir (g o ml) y sale en una receta de venta.
  def ingredients = Ingredient.where(unit: %w[g ml], id: counts.keys).to_a

  def counts
    @counts ||= begin
      until_time = @range.last.in_time_zone.end_of_day
      lines = StockCountLine.joins(:stock_count).merge(StockCount.closed).where(confirmed: false).where(created_at: ..until_time)
      found = lines.map { |l| [ l.ingredient_id, Count.new(at: l.created_at, diff: l.applied_at ? l.diff : 0.to_d, merma_id: l.merma_id) ] }
      manual = COUNT_NOTES.map { |n| InventoryMovement.where(kind: "ajuste").where("note LIKE ?", n) }.reduce(:or)
      found += manual.where(created_at: ..until_time).map { |m| [ m.ingredient_id, Count.new(at: m.created_at, diff: m.quantity.to_d) ] }
      found.group_by(&:first).transform_values { |list| list.map(&:last).sort_by(&:at) }
    end
  end

  # Los tramos del periodo que sirven: [desde, hasta, movimientos, lo que pedían las recetas].
  def spans_for(ingredient)
    spans = counts.fetch(ingredient.id, []).each_cons(2).select { |_, b| @range.cover?(day(b)) }
    return [] if spans.empty?
    moves = ingredient.inventory_movements.where(kind: USE_KINDS, created_at: spans.first.first.at..spans.last.last.at)
                      .pluck(:created_at, :kind, :quantity, :order_item_id)
    spans.filter_map do |a, b|
      used = moves.select { |at, *| at > a.at && at <= b.at }
      recipe = -used.sum(0.to_d) { |m| m[2].to_d }
      [ a, b, used, recipe ] if recipe.positive? && b.diff.abs <= recipe * MAX_RATIO
    end
  end

  # Lo que sobró de la otra leche en esos mismos días.
  def swapped(ingredient, since)
    other = Ingredient.find_by(external_id: SWAPS[ingredient.external_id]) if SWAPS.key?(ingredient.external_id)
    return 0.to_d unless other
    [ spans_for(other).select { |_, b, *| b.at > since }.sum(0.to_d) { |_, b, *| b.diff }, 0.to_d ].max
  end

  def measure(ingredient)
    good = spans_for(ingredient)
    recipe = good.sum(0.to_d, &:last)
    return if recipe.zero?
    swap = swapped(ingredient, good.first.first.at)
    extra = -good.sum(0.to_d) { |_, b, *| b.diff } - swap
    return if extra / recipe < MIN_RATIO

    sold = good.flat_map { |g| g[2] }.select { |_, kind, *| kind == "venta" }
    items = sold.filter_map { |m| m[3] }.uniq
    return if items.empty?
    # Lo que pide la receta en una porción promedio; lo preparado antes cuenta igual.
    portion = -sold.sum(0.to_d) { |m| m[2].to_d } / items.size
    return if recipe / portion < MIN_PORTIONS

    drink = OrderItem.where(id: items).joins(:product).where(products: { kind: "bebida" }).exists?
    row = Row.new(name: ingredient.name, unit: ingredient.unit, recipe: portion, extra: portion * extra / recipe, total: extra,
                  value: (extra * ingredient.effective_unit_cost.to_d).round(2), drink: drink, swapped: swap,
                  spans: good.map { |a, b, _, r| Span.new(from: day(a), to: day(b), recipe: portion, extra: portion * -b.diff / r, total: -b.diff) })
    [ row, good.filter_map { |_, b, *| b.merma_id }, good.map { |_, b, *| [ ingredient.id, day(b) ] } ]
  end

  def day(count) = count.at.in_time_zone.to_date
end
