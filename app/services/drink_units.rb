# En qué se puede medir cada insumo al probar una bebida, y cuánto es en la
# unidad del stock. "shot" y "pump" salen de lo que ya descuentan las opciones
# del menú (Shot extra de espresso, Pump de jarabe extra): si cambian ahí, cambian aquí.
class DrinkUnits
  OZ_ML = 29.5735.to_d
  OZ_G = 28.3495.to_d
  BASE = {
    "ml"  => { "ml" => 1.to_d, "oz" => OZ_ML },
    "l"   => { "ml" => 0.001.to_d, "oz" => OZ_ML / 1000, "l" => 1.to_d },
    "g"   => { "g" => 1.to_d, "oz" => OZ_G },
    "kg"  => { "g" => 0.001.to_d, "oz" => OZ_G / 1000, "kg" => 1.to_d },
    "pza" => { "pza" => 1.to_d }
  }.freeze
  MEASURES = { "shot" => "%shot extra%", "pump" => "%pump%" }.freeze
  # Para lo que no está en el stock.
  OUTSIDE = %w[ml oz g pza].freeze
  PLURALS = { "shot" => "shots", "pump" => "pumps", "pza" => "pzas" }.freeze

  # "2 shots", "1.5 oz"
  def self.quantity(amount, unit)
    "#{amount.to_d.round(2).to_s('F').sub(/\.?0+\z/, '')} #{amount.to_d == 1 ? unit : PLURALS.fetch(unit, unit)}"
  end

  # { "shot" => 20, "g" => 1, "oz" => 28.3495 }; la primera es la que sale elegida.
  def for(ingredient)
    MEASURES.keys.filter_map { |m| [ m, measures[m][ingredient.id] ] if measures[m][ingredient.id] }.to_h
            .merge(BASE.fetch(ingredient.unit))
  end

  private

  def measures
    @measures ||= MEASURES.to_h { |unit, pattern| [ unit, amounts_like(pattern) ] }.tap do |found|
      # El descafeinado se sirve con los mismos gramos por shot.
      grams = found["shot"].values.first
      decaf_ids.each { |id| found["shot"][id] ||= grams } if grams
    end
  end

  # { ingredient_id => lo que descuenta una unidad } (lo más usado, si varía).
  def amounts_like(pattern)
    OptionChoiceIngredient.joins(:ingredient, option_choice: :option_group)
                          .where("LOWER(option_groups.name) LIKE ?", pattern)
                          .where(option_groups: { active: true }, option_choices: { active: true })
                          .where("quantity_per_unit > 0")
                          .pluck(:ingredient_id, :quantity_per_unit).group_by(&:first)
                          .transform_values { |l| l.map(&:last).tally.max_by { |_, n| n }.first.to_d }
  end

  def decaf_ids = Ingredient.active.where(unit: "g").where("LOWER(name) LIKE ?", "%descafeinad%").pluck(:id)
end
