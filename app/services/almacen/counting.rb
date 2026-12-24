# Cómo se cuenta cada insumo en Procesos › Almacén y cómo se muestra.
#   envases = cerrados + el abierto por nivel (¼ ½ ¾)       → ninguno desde el 23 dic; se puede elegir en la lista
#   bascula = cerrados + lo abierto en gramos/ml            → café, leches, jarabes, salsas, chai, aderezos, alimentos
#   piezas  = piezas sueltas (o sobres)                     → vasos, tapas, sobres
module Almacen
  module Counting
    module_function

    MODES = %w[envases bascula piezas].freeze
    FRACTIONS = [ [ "Vacío", 0 ], [ "¼", 0.25 ], [ "½", 0.5 ], [ "¾", 0.75 ] ].freeze

    def mode(ing)
      return ing.count_mode if MODES.include?(ing.count_mode)
      ing.unit.to_s == "pza" ? "piezas" : "bascula"
    end

    # Unidades base (g, ml, pza) que vale un envase / bolsa / pieza.
    def unit_size(ing)
      size = ing.count_unit_size.to_d
      return size if size.positive?
      mode(ing) == "envases" ? 1000.to_d : (mode(ing) == "piezas" ? 1.to_d : 0.to_d)
    end

    # Diego (21 dic): lo que más se mueve se cuenta de verdad, sin "Sí, hay
    # eso". En el domingo 20 se confirmaron 108 de 142 sin contar y las
    # diferencias brincaban de un día a otro (azúcar: 0, 3 kg, 0).
    MUST_COUNT_SECTIONS = /\A(CAF|LECHE|POLVOS|JARABE|ENDULZ|DESECHABLE)/i
    MUST_COUNT_NAMES = /matcha|fresa|frutos|mango|piña|manga|queso|lechuga|jitomate|cebolla|pan masa/i
    def must_count?(ing)
      ing.daily_count || ing.section.to_s.match?(MUST_COUNT_SECTIONS) || ing.name.to_s.match?(MUST_COUNT_NAMES)
    end

    def sachets?(ing) = mode(ing) == "piezas" && ing.unit.to_s != "pza"

    # Palabra para un envase / bolsa: "botella", "envase", "bolsa", "paquete".
    def container_word(ing, plural: false)
      word =
        case ing.section.to_s
        when /LECHE/ then "envase"
        when /JARABE/ then "botella"
        when /CAF/ then (ing.unit.to_s == "ml" ? "garrafa" : "bolsa")
        when /POLVOS/ then (ing.unit.to_s == "ml" ? "botella" : "bolsa")
        else "paquete"
        end
      plural ? "#{word}s" : word
    end

    def piece_word(ing) = sachets?(ing) ? "sobres" : "piezas"

    def closed_label(ing)
      word = container_word(ing, plural: true)
      "#{word.capitalize} cerrad#{word.end_with?('as') ? 'as' : 'os'}"
    end

    # Jarabes: la botella vacía con dispensador pesa 106 g (Diego, 23 dic).
    SYRUP_BOTTLE_G = 106
    def syrup?(ing) = ing.section.to_s.start_with?("JARABE") && ing.unit.to_s == "ml"

    # Aviso extra de la tarjeta; nil si no hay.
    def tare_note(ing)
      "La botella de jarabe con dispensador pesa #{SYRUP_BOTTLE_G} g" if syrup?(ing) && mode(ing) == "bascula"
    end

    # Etiqueta del campo donde se escribe lo abierto.
    def loose_label(ing)
      return "¿Cuántos mililitros quedan?" if ing.unit.to_s == "ml"
      "#{unit_size(ing).positive? ? 'Lo abierto' : 'Peso'} (#{ing.unit})"
    end

    def hint(ing)
      case mode(ing)
      when "envases" then "#{closed_label(ing)} + el abierto"
      when "bascula"
        if unit_size(ing).positive?
          closed = closed_label(ing)
          return "#{closed} + lo abierto en la báscula" unless ing.unit.to_s == "ml"
          return "#{closed} + los ml #{closed.end_with?('as') ? 'de la abierta' : 'del abierto'}"
        end
        ing.unit.to_s == "ml" ? "Mide lo que hay, en ml" : "Pésalo en la báscula, sin el recipiente"
      else "Cuenta #{piece_word(ing)}"
      end
    end

    # De lo que capturó el barista a unidades base.
    def counted_from(ing, params)
      size = unit_size(ing)
      closed = params[:closed].to_s.strip.presence&.to_d || 0.to_d
      case mode(ing)
      when "envases"
        frac = params[:open].to_s.to_d.clamp(0, 0.99)
        (closed + frac) * size
      when "bascula"
        # Tarjeta abierta desde antes de pasar a ml: todavía manda el nivel (¼ ½ ¾).
        return (closed + params[:open].to_s.to_d.clamp(0, 0.99)) * size if params[:loose].nil? && params[:open].present?
        loose = params[:loose].to_s.tr(",", ".").strip.presence&.to_d || 0.to_d
        closed * size + loose
      else
        pieces = params[:pieces].to_s.strip.presence&.to_d || 0.to_d
        pieces * (size.positive? ? size : 1)
      end
    end

    # Para prellenar "Corregir" con lo que dice el sistema.
    def breakdown(ing, qty)
      qty = [ qty.to_d, 0 ].max
      size = unit_size(ing)
      case mode(ing)
      when "envases"
        closed = (qty / size).floor
        frac = ((qty - closed * size) / size * 4).round / 4.0
        if frac >= 1
          closed += 1
          frac = 0
        end
        { closed: closed, open: frac }
      when "bascula"
        return { closed: 0, loose: qty.round } unless size.positive?
        closed = (qty / size).floor
        { closed: closed, loose: (qty - closed * size).round }
      else
        { pieces: (qty / (size.positive? ? size : 1)).round }
      end
    end

    # "6.1 L", "4.24 kg", "40 piezas", "550 sobres", "3 envases y ½".
    def human(ing, qty)
      qty = qty.to_d
      case mode(ing)
      when "piezas"
        n = (qty / (unit_size(ing).positive? ? unit_size(ing) : 1)).round
        "#{n} #{n == 1 ? piece_word(ing).chomp('s') : piece_word(ing)}"
      else
        amount(ing.unit, qty)
      end
    end

    def detail(ing, qty)
      return nil unless mode(ing) == "envases"
      b = breakdown(ing, qty)
      frac = FRACTIONS.find { |_, v| v == b[:open] }&.first
      word = container_word(ing, plural: b[:closed] != 1)
      [ (b[:closed].positive? || b[:open].zero? ? "#{b[:closed]} #{word}" : nil),
        (b[:open].positive? ? "#{frac} abierto" : nil) ].compact.join(" + ")
    end

    def amount(unit, qty)
      qty = qty.to_d
      case unit.to_s
      when "ml" then qty.abs >= 1000 ? "#{trim(qty / 1000)} L" : "#{trim(qty)} ml"
      when "g"  then qty.abs >= 1000 ? "#{trim(qty / 1000)} kg" : "#{trim(qty)} g"
      else "#{trim(qty)} #{unit}"
      end
    end

    def trim(n)
      r = n.to_d.round(n.to_d.abs >= 10 ? 1 : 2)
      r == r.to_i ? r.to_i.to_s : r.to_s("F")
    end

    # "faltan 300 ml", "sobran 2 piezas".
    def diff_text(ing, diff)
      return "cuadra" if diff.zero?
      word = diff.negative? ? "faltan" : "sobran"
      "#{word} #{human(ing, diff.abs)}"
    end

    # Familias del conteo: el diario agrupa como lo pidió Diego; el domingo va por sección de la Matriz.
    DAILY_FAMILIES = [
      [ "Café", ->(i) { i.section.to_s.start_with?("CAF") } ],
      [ "Leches", ->(i) { i.section.to_s.start_with?("LECHE") } ],
      [ "Jarabes", ->(i) { i.section.to_s.start_with?("JARABE") } ],
      [ "Salsas y chais", ->(i) { i.section.to_s.start_with?("POLVOS") } ],
      [ "Aderezos", ->(i) { i.section.to_s.start_with?("ADEREZO") } ],
      [ "Alimentos", ->(i) { i.section.to_s.start_with?("ALIMENTO") } ],
      [ "Pan dulce", ->(i) { i.section.to_s.start_with?("POSTRE") } ],
      [ "Vasos y tapas", ->(i) { i.section.to_s.start_with?("DESECHABLE") || i.external_id == "COM-03" } ],
      [ "Sobres", ->(_) { true } ]
    ].freeze

    def groups(count)
      if count.kind == "diario"
        left = count.items.dup
        DAILY_FAMILIES.filter_map do |name, test|
          mine = left.select(&test)
          left -= mine
          [ name, mine ] if mine.any?
        end
      else
        count.items.group_by(&:section_label).to_a
      end
    end

    def slug(name) = I18n.transliterate(name.to_s).downcase.gsub(/[^a-z0-9]+/, "-").delete_prefix("-").delete_suffix("-")
  end
end
