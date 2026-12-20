module Orders
  # Promociones navideñas 2026 (captura de la página de regalos de Diego).
  # El barista elige en el pedido la promo que trae el cliente: una por ticket.
  # Lo regalado es una línea normal del pedido, así que el inventario se
  # descuenta igual que en cualquier venta; aquí solo se calcula el descuento.
  # Solo en el POS: no sale en la app.
  class ChristmasPromo
    # Último día que se aceptan (la página de regalos vale hasta el 26/12).
    LAST_DAY = Date.new(2026, 12, 26)

    PROMOS = {
      "3"  => "En la compra de cualquier bebida, llévate un pan dulce de regalo.",
      "5"  => "En la compra de un sándwich, llévate un americano de cortesía.",
      "7"  => "Pide tu bebida de 12 oz y te regalamos el cambio a 16 oz.",
      "9"  => "En la compra de cualquier café, llévate un rol de canela al 50%.",
      "11" => "Convierte tu chai en dirty chai sin costo adicional.",
      "13" => "Doble sello en tu tarjeta de lealtad con cualquier compra de café.",
      "15" => "En la compra de dos bebidas, llévate un sándwich al 50%.",
      "1"  => "2x1 en lattes.",
      "12" => "Ven con un amigo y obtengan un 30% de descuento en sus bebidas.",
      "14" => "20% de descuento en cualquier caramel macchiato."
    }.freeze

    # Cafés fríos y chais con café (los de café negro / café con leche ya cuentan por sección).
    COFFEE_NAMES = /\A\s*(iced americano|iced latte|iced caramel|espresso tonic|cold brew|iced dirty chai|iced moka|dirty chai)/i
    LATTES = /\A\s*(latte|iced latte)\b/i
    CARAMEL = /\A\s*(iced )?caramel macchiato/i
    AMERICANO = /\A\s*(iced )?americano\b/i
    DIRTY_TO_CHAI = { /\A\s*dirty chai/i => "Chai latte", /\A\s*iced dirty chai/i => "Iced Chai" }.freeze

    Result = Struct.new(:discounts, :missing, keyword_init: true) do
      def ok? = missing.nil?
      def total = discounts.values.sum(0.to_d)
    end

    def self.active?(now = Time.zone.now) = now.to_date <= LAST_DAY
    def self.label(code) = "Promo #{code}"
    def self.text(code) = PROMOS[code.to_s]
    def self.valid?(code) = PROMOS.key?(code.to_s)

    # Recalcula los descuentos de las líneas del pedido según su promo
    # (o los quita todos si ya no tiene). No toca orders.total: lo hace recalc_total!.
    def self.refresh!(order)
      items = order.order_items.reload.includes(:product, :chosen_options, :extras).to_a
      result = order.promo.present? && !order.staff? ? new(order.promo, items).evaluate : Result.new(discounts: {}, missing: nil)
      items.each do |item|
        discount = result.discounts.fetch(item.id, 0.to_d).round(2)
        line = [ item.gross_total - discount, 0.to_d ].max
        next if item.promo_discount.to_d == discount && item.line_total.to_d == line
        item.update_columns(promo_discount: discount, line_total: line, updated_at: Time.current)
      end
      result
    end

    def self.evaluate(order)
      items = order.order_items.includes(:product, :chosen_options, :extras).to_a
      new(order.promo, items).evaluate
    end

    def self.coffee?(product)
      return false unless product.drink?
      return false if product.name.to_s.match?(/\brefill\b/i)
      product.subkind.in?(%w[cafe_con_leche cafe_negro]) || product.name.to_s.match?(COFFEE_NAMES)
    end

    # Igual que para los sellos: sin agua, refrescos ni refill.
    def self.drink?(product) = AppLink::Loyalty.stamps?(product)

    def initialize(code, items)
      @code = code.to_s
      # Lo que ya va gratis (premio de la app o cortesía) no cuenta ni se descuenta.
      @items = items.reject { |i| i.reward.present? || i.staff_courtesy? }
      @discounts = Hash.new(0.to_d)
    end

    def evaluate
      return Result.new(discounts: {}, missing: "Esa promo no existe.") unless self.class.valid?(@code)
      missing = send("promo_#{@code}")
      Result.new(discounts: missing ? {} : @discounts.to_h, missing: missing)
    end

    private

    # Una unidad por línea: [[item, precio de una pieza con extras]], la más barata primero
    # cuando hay que escoger (2x1) o la que esté (regalos de 1 pieza).
    def units(items)
      items.flat_map { |i| Array.new(i.quantity.to_i) { [ i, i.gross_total / [ i.quantity.to_i, 1 ].max ] } }
    end

    def count(&block) = @items.select { |i| block.call(i.product) }.sum { |i| i.quantity.to_i }

    def named(regex) = @items.select { |i| i.product.name.to_s.match?(regex) }

    def give(item, amount)
      @discounts[item.id] += amount.to_d
    end

    def size_extra(item)
      item.chosen_options.select { |c| c.option_group_name.to_s.strip.downcase.in?(OptionGroup::SIZE_NAMES) }
          .sum { |c| c.extra_price.to_d * c.quantity.to_i }
    end

    # Extras de una pieza (todo lo que no es el precio base ni el tamaño).
    def extras_of(item) = (item.modifiers_price.to_d - size_extra(item))

    # 3: pan dulce gratis con cualquier bebida.
    def promo_3
      return "Agrega una bebida." if count { |p| self.class.drink?(p) }.zero?
      pan = units(named(/\A\s*pan dulce/i)).first
      return "Agrega el pan dulce de regalo." unless pan
      give(pan[0], pan[1])
      nil
    end

    # 5: americano de cortesía con un sándwich. Si es de 16 oz o helado se paga solo la diferencia.
    def promo_5
      return "Agrega el sándwich." if count { |p| p.name.to_s.match?(/\As[aá]ndwich/i) }.zero?
      unit = units(named(AMERICANO)).first
      return "Agrega el americano de regalo." unless unit
      item, price = unit
      base = Product.where("LOWER(name) = ?", "americano").pick(:price).to_d
      base = item.unit_price.to_d if base.zero?
      give(item, [ price, [ item.unit_price.to_d, base ].min + extras_of(item) ].min)
      nil
    end

    # 7: el cambio de 12 a 16 oz gratis en una bebida.
    def promo_7
      item = @items.select { |i| i.chosen_options.any? { |c| c.option_group_name.to_s.strip.downcase.in?(OptionGroup::SIZE_NAMES) && c.choice_name.to_s.include?("16") } }
                   .max_by { |i| size_extra(i) }
      return "Elige 16 oz en la bebida." unless item && size_extra(item).positive?
      give(item, size_extra(item))
      nil
    end

    # 9: rol de canela al 50% con cualquier café (los extras del rol no se cobran).
    def promo_9
      return "Agrega un café." if count { |p| self.class.coffee?(p) }.zero?
      rol = named(/\A\s*rol de canela/i).first
      return "Agrega el rol de canela." unless rol
      give(rol, rol.unit_price.to_d / 2 + rol.modifiers_price.to_d)
      nil
    end

    # 11: el dirty chai se cobra al precio del chai.
    def promo_11
      @items.each do |item|
        target = DIRTY_TO_CHAI.find { |re, _| item.product.name.to_s.match?(re) }&.last
        next unless target
        chai = Product.find_by(name: target)
        next unless chai
        diff = item.unit_price.to_d - chai.price.to_d
        next unless diff.positive?
        give(item, diff)
        return nil
      end
      "Agrega el dirty chai (o iced dirty chai)."
    end

    # 13: doble sello; el descuento es 0, los sellos los manda AppLink::Loyalty.
    def promo_13
      count { |p| self.class.coffee?(p) }.zero? ? "Agrega un café." : nil
    end

    # 15: sándwich al 50% con dos bebidas (los extras del sándwich no se cobran).
    def promo_15
      return "Agrega dos bebidas." if count { |p| self.class.drink?(p) } < 2
      sandwich = @items.find { |i| i.product.name.to_s.match?(/\As[aá]ndwich/i) }
      return "Agrega el sándwich." unless sandwich
      give(sandwich, sandwich.unit_price.to_d / 2 + sandwich.modifiers_price.to_d)
      nil
    end

    # 1: 2x1 en lattes: la más barata del par sale gratis, con todo y extras.
    def promo_1
      lattes = units(named(LATTES)).sort_by { |_, price| price }
      return "Agrega dos lattes." if lattes.size < 2
      item, price = lattes.first
      give(item, price)
      nil
    end

    # 12: 30% en todas las bebidas (mínimo dos).
    def promo_12
      drinks = @items.select { |i| self.class.drink?(i.product) }
      return "Agrega al menos dos bebidas." if drinks.sum { |i| i.quantity.to_i } < 2
      drinks.each { |i| give(i, i.gross_total * BigDecimal("0.30")) }
      nil
    end

    # 14: 20% en cada caramel macchiato.
    def promo_14
      list = named(CARAMEL)
      return "Agrega el caramel macchiato." if list.empty?
      list.each { |i| give(i, i.gross_total * BigDecimal("0.20")) }
      nil
    end
  end
end
