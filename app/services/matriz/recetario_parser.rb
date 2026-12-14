module Matriz
  # Reads the "Recetario" tab of Matriz exactly as Diego writes it (cost cards
  # side by side) and turns it into recipe rows for the POS, using the
  # "Equivalencias POS" tab to translate names.
  #
  # A card looks like:
  #   Nombre | Latte 12oz
  #   ...
  #   No. Porciones | 1
  #   ...
  #   Pasos | Ingredientes | Cantidad | Unidad | ...
  #         | Cafe en grano | 20 | gr
  #         | Leche         | 210 | ml
  #   ...   (until "Costo Insumos")
  #   Costo Total (costo + gastos) | $22.60   <- what one piece costs us
  #
  # Equivalencias rows (header row is skipped):
  #   TIPO | NOMBRE | EN EL POS | TAMAÑO | SE ELIGE EN | CANTIDAD | SOLO EN PRODUCTO
  #   bebida | Latte 12oz | Latte | 12 oz
  #   insumo | Leche | Leche entera | | Leche
  #   insumo | Cuchara | NO DESCONTAR
  #   opcion | Leche: Avena | Leche de avena
  #   producto | Coca | Coca | | | 1            (products without a card)
  #   producto | Pie | POS-03 | | Sabor | 1     (the piece of the flavor picked)
  #   opcion | Shot extra de espresso: Shot extra de espresso | Café en grano | | | 20
  #   preparacion | Pesto | Pesto        (card of something the baristas prepare
  #                                        (aderezo, cold brew) → its insumo;
  #                                        quantities ÷ "Rendimiento" = per gram/ml;
  #                                        the "Pasos" column = how to prepare it)
  class RecetarioParser
    SKIP = [ "no descontar", "no se descuenta", "-" ].freeze
    MAX_INGREDIENT_ROWS = 25

    Card = Struct.new(:name, :portions, :yield_amount, :ingredients, :total_cost, :steps, keyword_init: true)
    COST_ROWS = 60

    attr_reader :errors, :notes, :recipes, :options, :costs, :preparations, :preparation_steps

    def initialize(grid, equivalencias)
      @grid = Array(grid).map { |row| Array(row).map { |v| v.to_s.strip } }
      @eq = Array(equivalencias).map { |row| Array(row).map { |v| v.to_s.strip } }
      @errors = []
      @notes = []
      @recipes = []
      @options = []
      @costs = []
      @preparations = []
      @preparation_steps = {}
    end

    def call
      load_equivalencias
      cards.each { |card| add_card(card) }
      self
    end

    def cards
      @cards ||= begin
        found = []
        @grid.each_with_index do |row, r|
          row.each_with_index do |cell, c|
            next unless cell.casecmp?("Nombre") && row[c + 1].present?
            found << read_card(r, c)
          end
        end
        found.compact
      end
    end

    private

    def read_card(r, c)
      name = @grid[r][c + 1]
      portions = 1.to_d
      yield_amount = nil
      header = nil
      (r + 1..[ r + 15, @grid.size - 1 ].min).each do |i|
        label = @grid[i][c].to_s
        portions = number(@grid[i][c + 1]) || portions if label.casecmp?("No. Porciones")
        yield_amount = number(@grid[i][c + 1]) if label.casecmp?("Rendimiento")
        if @grid[i][c + 1].to_s.casecmp?("Ingredientes")
          header = i
          break
        end
      end
      return nil unless header

      ingredients = []
      steps = []
      (header + 1..[ header + MAX_INGREDIENT_ROWS, @grid.size - 1 ].min).each do |i|
        row = @grid[i]
        break if row[c + 4].to_s.casecmp?("Costo Insumos")
        steps << row[c].to_s if row[c].present?
        ing = row[c + 1].to_s
        next if ing.blank?
        ingredients << { name: ing, quantity: row[c + 2], unit: row[c + 3] }
      end
      portions = 1.to_d unless portions&.positive?
      Card.new(name: name, portions: portions, yield_amount: yield_amount, ingredients: ingredients,
               total_cost: total_cost(header, c), steps: steps)
    end

    # "Costo Total (costo + gastos)" of the card: the first number to the
    # right of that label, below the ingredients.
    def total_cost(header, c)
      (header + 1..[ header + COST_ROWS, @grid.size - 1 ].min).each do |i|
        row = @grid[i]
        (c..c + 8).each do |j|
          next unless row[j].to_s.downcase.start_with?("costo total")
          row[(j + 1)..(j + 4)].to_a.each do |v|
            n = number(v)
            return n if n&.positive?
          end
        end
        # Stop at the next card below.
        break if i > header && row[c].to_s.casecmp?("Nombre")
      end
      nil
    end

    def load_equivalencias
      @drinks = {}
      @insumos = {}
      @prepared = {}
      @eq.drop(1).each do |row|
        tipo, nombre, pos, tamano, elige, cantidad, producto = row
        next if nombre.blank?
        case tipo.to_s.downcase
        when "bebida"
          (@drinks[nombre.downcase] ||= []) << { producto: pos, tamano: tamano.presence }
        when "preparacion", "preparación"
          @prepared[nombre.downcase] = pos
        when "insumo"
          @insumos[nombre.downcase] = { insumo: pos, elegido_en: elige.presence }
        when "producto"
          # Product without a card (bottles, desserts): one ingredient, fixed quantity.
          # "SE ELIGE EN" (Pie → Sabor): the piece is the one of the flavor picked.
          @recipes << { "producto" => nombre, "tamano" => tamano.presence, "insumo" => pos,
                        "cantidad" => cantidad, "elegido_en" => elige.to_s.strip.presence, "tarjeta" => nombre }
        when "opcion", "opción"
          grupo, opcion = nombre.split(":", 2).map { |s| s.to_s.strip }
          opcion = grupo if opcion.blank?
          @options << { "producto" => producto.presence || "todas", "grupo" => grupo, "opcion" => opcion,
                        "insumo" => pos, "cantidad" => cantidad.presence }
        end
      end
    end

    def add_card(card)
      return add_preparation(card) if @prepared[card.name.downcase]

      targets = @drinks[card.name.downcase] || [ { producto: card.name, tamano: nil } ]
      if card.total_cost
        targets.each do |t|
          next if t[:producto].to_s.downcase.in?(SKIP)
          @costs << { "producto" => t[:producto], "tamano" => t[:tamano], "costo" => card.total_cost, "tarjeta" => card.name }
        end
      end
      card.ingredients.each do |ing|
        map = @insumos[ing[:name].downcase] || { insumo: ing[:name], elegido_en: nil }
        next if SKIP.include?(map[:insumo].to_s.downcase)
        qty = number(ing[:quantity])
        if qty.nil?
          errors << "Recetario · #{card.name}: la cantidad de \"#{ing[:name]}\" (\"#{ing[:quantity]}\") no es un número."
          next
        end
        # Batch cards (Cold Brew: 11 portions) divide what goes into the batch;
        # cups, lids and other pieces are per drink already.
        piece = ing[:unit].to_s.strip.downcase.in?(%w[pza pieza piezas])
        per_drink = piece ? qty : (qty / card.portions).round(3)
        targets.each do |t|
          next if t[:producto].to_s.downcase.in?(SKIP)
          @recipes << { "producto" => t[:producto], "tamano" => t[:tamano], "insumo" => map[:insumo],
                        "cantidad" => per_drink, "elegido_en" => map[:elegido_en], "tarjeta" => card.name }
        end
      end
    end

    # Something the baristas prepare (Pesto, Cold Brew): what goes into
    # 1 gram / ml of it, and the steps written in its "Pasos" column.
    def add_preparation(card)
      output = @prepared[card.name.downcase]
      grams = card.yield_amount
      unless grams&.positive?
        errors << "Recetario · #{card.name}: falta el \"Rendimiento\" (los gramos o ml que salen)."
        return
      end
      @preparation_steps[output] = card.steps.join("\n")
      card.ingredients.each do |ing|
        map = @insumos[ing[:name].downcase] || { insumo: ing[:name] }
        next if SKIP.include?(map[:insumo].to_s.downcase)
        qty = number(ing[:quantity])
        if qty.nil?
          errors << "Recetario · #{card.name}: la cantidad de \"#{ing[:name]}\" (\"#{ing[:quantity]}\") no es un número."
          next
        end
        next unless qty.positive?
        @preparations << { "salida" => output, "insumo" => map[:insumo], "por_gramo" => (qty / grams).round(6),
                           "tarjeta" => card.name }
      end
    end

    def number(raw)
      s = raw.to_s.strip.delete("$").delete(",")
      return nil if s.blank? || s == "-"
      BigDecimal(s)
    rescue ArgumentError
      nil
    end
  end
end
