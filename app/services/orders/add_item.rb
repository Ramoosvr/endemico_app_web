module Orders
  # Adds one product to an open order with what was picked in its pop-up
  # (size, flavor, milk, extras, "sin …"). Used by the POS cart and by
  # "Pruebas y cortesías", so a cortesía discounts exactly what a sale would.
  # With free: true every price is 0 (cortesías and pruebas bring no money).
  # Returns the new item, or raises Orders::AddItem::Invalid with the reason.
  class AddItem
    class Invalid < StandardError; end

    MAX_COUNTER = 10

    def self.call(...) = new(...).call

    def initialize(order:, product:, params:, notes: nil, free: false)
      @order = order
      @product = product
      @params = params
      @notes = notes
      @free = free
    end

    def call
      quantity = @params[:quantity].to_i
      quantity = 1 if quantity < 1
      raise Invalid, "#{@product.name} está agotado." unless @product.sellable?

      remove_ids   = Array(@params[:remove_ingredient_ids]).map(&:to_i).reject(&:zero?)
      extra_pi_ids = Array(@params[:extra_product_ingredient_ids]).map(&:to_i).reject(&:zero?)
      choice_ids   = Array(@params[:option_choice_ids]).map(&:to_i).reject(&:zero?)

      extras     = @product.product_ingredients.where(id: extra_pi_ids)
      removables = @product.product_ingredients.defaults.where(ingredient_id: remove_ids)
      choices    = OptionChoice.joins(option_group: :product)
                               .where(products: { id: @product.id }, id: choice_ids)
                               .where(option_groups: { active: true }, active: true, available: true)
                               .where.not(option_groups: { selection_mode: "counter" })
                               .includes(:option_group).order(:position, :id).to_a
      sold_out = choices.find { |c| !c.available }
      raise Invalid, "#{sold_out.option_group.name}: #{sold_out.name} está agotado." if sold_out

      unpicked = @product.option_groups.select { |g| g.active && g.must_pick? }
                         .find { |g| choices.none? { |c| c.option_group_id == g.id } }
      raise Invalid, "Elige #{unpicked.name} antes de agregarlo." if unpicked

      too_many = choices.group_by(&:option_group).find { |og, picked| og.max_picks && picked.size > og.max_picks }&.first
      raise Invalid, "En #{too_many.name} puedes elegir máximo #{too_many.max_picks}." if too_many

      counters = counter_choices
      raise Invalid, "Elige el sabor del extra antes de agregarlo." if counters.nil?

      OrderItem.transaction do
        price = money { @order.price_for(@product) }
        item = @order.order_items.create!(
          product: @product,
          quantity: quantity,
          unit_price: price,
          modifiers_price: 0,
          line_total: price * quantity,
          discount_percent: @free ? 0 : discount_percent,
          notes: @notes
        )

        removables.each do |pi|
          item.removed_ingredients.create!(ingredient_id: pi.ingredient_id, ingredient_name: pi.ingredient.name)
        end

        extras.each do |pi|
          item.extras.create!(
            ingredient_id: pi.ingredient_id,
            ingredient_name: pi.ingredient.name,
            extra_price: money { @order.extra_for(pi.extra_price) }
          )
        end

        # In "elegir varias" groups with included picks (Sandwich "Aderezo"),
        # the first pick is included and each one after it costs extra.
        picks = Hash.new(0)
        sachets = hash_param(:choice_qty)
        choices.each do |oc|
          og = oc.option_group
          item.chosen_options.create!(
            option_choice_id: oc.id,
            option_group_name: og.name,
            choice_name: oc.name,
            extra_price: money { @order.choice_extra_for(@product, oc, og.pick_price(oc, picks[og.id])) },
            # Endulzante: 1 o 2 sobres (choice_qty[group_id]); lo demás va de a 1.
            quantity: og.sachet_count(oc, sachets[og.id.to_s])
          )
          picks[og.id] += 1
        end

        counters.each do |oc, count|
          item.chosen_options.create!(
            option_choice_id: oc.id,
            option_group_name: oc.option_group.name,
            choice_name: oc.name,
            extra_price: money { @order.extra_for(oc.extra_price) },
            quantity: count
          )
        end

        item.recalc_line_total!
        @order.recalc_total!
        item
      end
    end

    private

    def money
      @free ? 0.to_d : yield
    end

    # Descuento del pop-up: discount_percent = 10/15/20/30/40/50, o "custom"
    # con discount_custom (1 a 100). Sin elegir = 0.
    def discount_percent
      raw = @params[:discount_percent].to_s
      raw = @params[:discount_custom].to_s if raw == "custom"
      pct = raw.tr(",", ".").to_d
      raise Invalid, "El descuento debe ser de 0 a 100%." if pct.negative? || pct > 100
      pct.round(2)
    end

    # Counter groups arrive as counter_qty[group_id] = n and, when the group has
    # several choices (e.g. pump flavors), counter_choice[group_id] = choice id.
    # Returns [[choice, n], ...], or nil when a flavor is missing.
    def counter_choices
      qtys  = hash_param(:counter_qty)
      picks = hash_param(:counter_choice)
      groups = @product.option_groups.where(selection_mode: "counter").includes(:option_choices)

      groups.filter_map do |og|
        count = qtys[og.id.to_s].to_i.clamp(0, MAX_COUNTER)
        next if count.zero?

        choices = og.option_choices.select(&:available)
        return nil if choices.empty?

        choice =
          if og.option_choices.size == 1
            choices.first
          else
            choices.find { |c| c.id == picks[og.id.to_s].to_i }
          end
        return nil if choice.nil?

        [ choice, count ]
      end
    end

    def hash_param(key)
      value = @params[key]
      return {} if value.blank?
      value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value.to_h.stringify_keys
    end
  end
end
