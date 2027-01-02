module AppLink
  # Traductor entre el menú de la app y el del POS.
  #
  # La app guarda cada producto con su id del POS (pos_id) y los extras con
  # nombres propios ("milk" → "oat"). Aquí se traducen a los grupos y opciones
  # del POS por NOMBRE (sin acentos ni mayúsculas), así que si alguien cambia
  # un precio en el Backoffice no se rompe nada. Si una opción no existe en el
  # POS, el pedido se marca para revisión en vez de adivinar.
  module Menu
    # grupo de la app => [nombres del grupo en el POS], { opción de la app => [nombres en el POS] }
    GROUPS = {
      "sweetener" => [ [ "Endulzante" ], {
        "noSweetener" => [ "Sin endulzante" ], "sugar" => [ "Azúcar" ], "splenda" => [ "Splenda" ],
        "stevia" => [ "Stevia" ], "brownSugar" => [ "Mascabado" ]
      } ],
      "shot" => [ [ "Shot extra de espresso", "Shot extra" ], { "extraShot" => [ "Shot extra de espresso", "Shot extra" ] } ],
      "syrup" => [ [ "Pump de jarabe extra", "Pump extra" ], {
        "vanilla" => [ "Vainilla" ], "vanillaSugarFree" => [ "Vainilla sugar free" ], "vanillaFrench" => [ "Vainilla francesa" ],
        "caramel" => [ "Caramelo" ], "caramelSugarFree" => [ "Caramelo sugar free" ],
        "banana" => [ "Banana" ], "coconutSyrup" => [ "Coco" ], "hazelnut" => [ "Avellana" ], "irishCream" => [ "Crema irlandesa" ]
      } ],
      "milk" => [ [ "Leche" ], {
        "wholeMilk" => [ "Entera" ], "lactoseFree" => [ "Deslactosada light", "Deslactosada" ],
        "almond" => [ "Almendra" ], "coconut" => [ "Coco" ], "oat" => [ "Avena" ], "soy" => [ "Soya" ]
      } ],
      "flavor" => [ [ "Sabor" ], {
        "vanilla" => [ "Vainilla" ], "vanillaSugarFree" => [ "Vainilla sugar free" ], "vanillaFrench" => [ "Vainilla francesa" ],
        "caramel" => [ "Caramelo" ], "caramelSugarFree" => [ "Caramelo sugar free" ],
        "banana" => [ "Banana" ], "coconutSyrup" => [ "Coco" ], "hazelnut" => [ "Avellana" ], "irishCream" => [ "Crema irlandesa" ]
      } ],
      "water" => [ [ "Agua" ], { "regularWater" => [ "Agua normal" ], "coconutWater" => [ "Agua de coco" ] } ],
      "protein" => [ [ "Proteína extra", "Proteína" ], { "vanilla" => [ "Vainilla" ], "chocolate" => [ "Chocolate" ] } ],
      "chaiFlavor" => [ [ "Sabor" ], { "vanilla" => [ "Vainilla" ], "spices" => [ "Especias" ] } ],
      "frappeFlavor" => [ [ "Sabor" ], {
        "original" => [ "Original" ], "vanilla" => [ "Vainilla" ], "taro" => [ "Taro" ],
        "oreo" => [ "Oreo" ], "caramel" => [ "Caramelo" ], "chocolate" => [ "Chocolate" ]
      } ],
      "teaFlavor" => [ [ "Sabor" ], {
        "mandarinGinger" => [ "Mandarina y Jengibre" ], "blackCherry" => [ "Black Cherry" ],
        "redBerries" => [ "Frutos Rojos" ], "blueButterfly" => [ "Blue Butterfly" ],
        "sweetCranberry" => [ "Dulce Arándano" ], "lychee" => [ "Litchi" ], "amaretto" => [ "Amaretto" ],
        "strawberryKiwi" => [ "Fresa Kiwi" ], "passionFruit" => [ "Maracuyá" ]
      } ],
      "tea" => [ [ "Sabor" ], {
        "assamBlack" => [ "Negro (Assam)" ], "templeGreen" => [ "Verde (Temple of Heaven)" ],
        "almondCinnamon" => [ "Almendras a la canela" ], "lemon" => [ "Limón (sobre)" ],
        "lemonGinger" => [ "Limón con jengibre (sobre)" ], "appleCinnamon" => [ "Manzana canela (sobre)" ],
        "greenBag" => [ "Verde (sobre)" ], "blackBag" => [ "Negro (sobre)" ]
      } ],
      "pastry" => [ [ "Pan" ], {
        "concha" => [ "Concha" ], "oreja" => [ "Oreja" ], "strudel" => [ "Strudel" ],
        "chocolatin" => [ "Chocolatín" ], "muffin" => [ "Muffin" ]
      } ],
      "pieFlavor" => [ [ "Sabor" ], { "pieGuava" => [ "Guayaba" ], "pieCheese" => [ "Queso" ], "pieBanana" => [ "Plátano", "Platano" ] } ],
      "bread" => [ [ "Pan" ], { "baguette" => [ "Baguette" ], "bagel" => [ "Bagel" ], "sourdough" => [ "Pan de masa madre", "Masa madre" ] } ],
      "dressing" => [ [ "Aderezo" ], { "creamCheese" => [ "Filadelfia", "Queso crema" ], "pesto" => [ "Pesto" ], "chipotle" => [ "Chipotle" ] } ]
    }.freeze

    # "Sabor" es el jarabe opcional en lattes y el sabor obligatorio del chai,
    # del frappé, de tisanas/refreshers, de los tés y del pie. "Pan" es el del sándwich y el del pan dulce.
    REQUIRED_ONLY = { "chaiFlavor" => true, "flavor" => false, "frappeFlavor" => true, "teaFlavor" => true, "tea" => true, "pieFlavor" => true }.freeze

    SIZE_GROUP = "tamano".freeze
    COFFEE_GROUP = "cafe".freeze
    # Spanish latte: en el POS caliente o frío va en el tamaño ("Frío 16 oz");
    # en la app es un grupo aparte.
    TEMPERATURE_GROUP = "temperature".freeze
    TEMPERATURES = { "hotDrink" => "caliente", "coldDrink" => "frio" }.freeze

    module_function

    def norm(text)
      I18n.transliterate(text.to_s).downcase.strip.squeeze(" ")
    end

    def find_group(product, names, app_group = nil)
      wanted = names.map { |n| norm(n) }
      required = REQUIRED_ONLY[app_group.to_s]
      product.option_groups.find do |g|
        wanted.include?(norm(g.name)) && (required.nil? || g.required == required)
      end
    end

    # Al revés: una opción elegida en el POS ("Leche: Avena") → ids de la app ["milk", "oat"].
    # Para "falta solo esa opción" en un cambio. nil si la app no la conoce.
    def app_option_for(chosen)
      group = chosen.option_choice&.option_group
      return nil unless group
      pos_names = group.option_choices.map { |c| norm(c.name) }
      # Varios grupos de la app se llaman igual en el POS ("Sabor", "Pan"): gana el que
      # conoce más opciones de ese grupo (Vainilla del frappé no es Vainilla del chai).
      candidates = GROUPS.filter_map do |app_group, (group_names, choice_names)|
        next unless group_names.any? { |n| norm(n) == norm(group.name) }
        required = REQUIRED_ONLY[app_group]
        next unless required.nil? || group.required == required
        app_choice = choice_names.find { |_, names| names.any? { |n| norm(n) == norm(chosen.choice_name) } }&.first
        next unless app_choice
        known = choice_names.values.flatten.map { |n| norm(n) }
        [ (pos_names & known).size, app_group, app_choice ]
      end
      best = candidates.max_by(&:first)
      best && best.drop(1)
    end

    # Diego (17/dic): en el POS la leche ya no viene marcada, el barista la
    # elige en cada bebida. Un pedido de la app que no manda leche (builds
    # viejos en Smoothies) sigue tomando Entera, como antes.
    # Diego (21/dic): el Frappé lleva crema batida en su receta; mientras la
    # app no la pregunte, un pedido de la app va con crema batida.
    APP_DEFAULTS = { "leche" => "Entera", "crema batida" => "Con crema batida" }.freeze

    def app_default_choice(group)
      name = APP_DEFAULTS[norm(group.name)]
      return nil unless name
      choice = find_choice(group, name)
      choice if choice&.available
    end

    # "12 oz", o "Caliente 12 oz" / "Frío 16 oz" en las que se piden calientes o frías.
    def size_choice(group, size, selections)
      picked = (selections || {})[TEMPERATURE_GROUP]&.find { |_, count| count.to_i.positive? }&.first
      temperature = TEMPERATURES[picked.to_s]
      group.option_choices.find do |c|
        name = norm(c.name)
        name.match?(/(\A|\s)#{size.to_i} oz/) && (temperature.nil? || name.include?(temperature))
      end
    end

    def find_choice(group, names)
      wanted = Array(names).map { |n| norm(n) }
      group.option_choices.find { |c| wanted.include?(norm(c.name)) }
    end

    # Lo que pidió la app traducido al POS: [[OptionChoice, cantidad], ...] y la
    # lista de lo que no existe en el POS (va como nota para el barista, así el
    # pedido no se detiene). Solo un producto que no existe detiene el pedido.
    class Unmapped < StandardError; end

    def choices_for(product, size:, decaf:, selections:)
      picked = []
      used_groups = []
      missing = []

      size_group = product.option_groups.find { |g| norm(g.name) == SIZE_GROUP }
      if size_group
        choice = size.present? ? size_choice(size_group, size, selections) : size_group.preselected_choice
        if choice
          picked << [ choice, 1 ]
          used_groups << size_group
        else
          missing << "Tamaño #{size} oz"
        end
      end

      coffee_group = product.option_groups.find { |g| norm(g.name) == COFFEE_GROUP }
      if coffee_group
        choice = find_choice(coffee_group, decaf ? "Descafeinado" : "Normal") || (decaf ? nil : coffee_group.preselected_choice)
        missing << "Descafeinado" if decaf && choice.nil?
        if choice
          picked << [ choice, 1 ]
          used_groups << coffee_group
        end
      elsif decaf
        missing << "Descafeinado"
      end

      (selections || {}).except(TEMPERATURE_GROUP).each do |app_group, app_choices|
        group_names, choice_names = GROUPS[app_group.to_s]
        group = group_names && find_group(product, group_names, app_group)

        (app_choices || {}).each do |app_choice, count|
          count = count.to_i
          next if count <= 0
          choice = group && find_choice(group, choice_names[app_choice.to_s] || [])
          # Agotada (se acabó su insumo): va como "falta" para que el barista ofrezca otra.
          choice = nil if choice && !choice.available
          if choice
            # Contadores hasta 10; el endulzante, 1 o 2 sobres; lo demás de a 1.
            picked << [ choice, group.counter? ? count.clamp(1, 10) : group.sachet_count(choice, count) ]
          else
            label = choice_names&.dig(app_choice.to_s)&.first || app_choice
            missing << "#{group&.name || group_names&.first || app_group}: #{label}#{count > 1 ? " ×#{count}" : ""}"
          end
        end
        used_groups << group if group
      end

      # Lo que el cliente no eligió toma lo de siempre del POS (Entera, Sin endulzante...).
      product.option_groups.each do |group|
        next if used_groups.include?(group) || group.counter?
        next unless group.required
        default = group.preselected_choice || app_default_choice(group)
        if default
          picked << [ default, 1 ]
        else
          missing << "elegir #{group.name}"
        end
      end

      [ picked, missing ]
    end

    # Precios del POS para el menú de la app: { pos_id => { "12" => 95, "16" => 115 } }
    # y { grupo de la app => { opción => precio } }. Solo lee; nunca cambia el POS.
    # Diego (22/dic): lo que se prepara por lote (Sandwich) siempre sale en la app;
    # sin preparados se hace al momento, igual que en la caja.
    def export(pos_ids)
      products = Product.where(id: pos_ids).includes(option_groups: :option_choices).index_by(&:id)
      prices = {}
      choice_prices = Hash.new { |h, k| h[k] = {} }

      products.each_value do |product|
        size_group = product.option_groups.find { |g| norm(g.name) == SIZE_GROUP }
        base = product.price.to_d
        prices[product.id] =
          if size_group
            # Si un tamaño se vende caliente y frío, la app usa el precio del primero.
            size_group.option_choices.select(&:available).reverse.to_h do |c|
              [ norm(c.name)[/\d+/], (base + c.extra_price.to_d).to_f ]
            end.compact
          else
            { "single" => base.to_f }
          end

        GROUPS.each do |app_group, (group_names, choice_names)|
          group = find_group(product, group_names, app_group)
          next unless group
          choice_names.each do |app_choice, names|
            choice = find_choice(group, names)
            next unless choice&.available
            price = choice.extra_price.to_f
            # Si dos productos cobran distinto el mismo extra, la app usa el más alto.
            current = choice_prices[app_group][app_choice]
            choice_prices[app_group][app_choice] = [ current || price, price ].max
          end
        end
      end

      { products: products.values.map { |p| { pos_id: p.id, active: p.active && (p.batch_production? || p.stock.to_i.positive?), prices: prices[p.id] } },
        choices: choice_prices }
    end
  end
end
