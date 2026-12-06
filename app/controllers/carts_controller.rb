class CartsController < ApplicationController
  before_action :set_order

  def show
    redirect_to main_path
  end

  # Called from the "¿A nombre de quién?" step. When it was opened by tapping a
  # product, continue with it: open its pop-up, or add it if it has no options.
  def set_name
    name = params[:customer_name].to_s.strip.presence
    @order.update(customer_name: name)

    home = @order.staff? ? :baristas_path : :main_path
    product = Product.active.find_by(id: params[:product_id])
    if product.nil? || product.stock.to_i <= 0
      redirect_to send(home)
    elsif product.customizable?
      redirect_to send(home, abrir: product.id)
    else
      add_plain_item(product)
      redirect_to send(home), notice: "#{product.name} agregado."
    end
  end

  def add_item
    product = Product.find(params[:product_id])
    quantity = params[:quantity].to_i
    quantity = 1 if quantity < 1

    remove_ids = Array(params[:remove_ingredient_ids]).map(&:to_i).reject(&:zero?)
    extra_pi_ids = Array(params[:extra_product_ingredient_ids]).map(&:to_i).reject(&:zero?)
    choice_ids = Array(params[:option_choice_ids]).map(&:to_i).reject(&:zero?)
    notes = params[:notes].to_s.strip.presence

    extras      = product.product_ingredients.where(id: extra_pi_ids)
    removables  = product.product_ingredients.defaults.where(ingredient_id: remove_ids)
    choices     = OptionChoice.joins(option_group: :product)
                              .where(products: { id: product.id }, id: choice_ids)
                              .where(option_groups: { active: true }, active: true, available: true)
                              .where.not(option_groups: { selection_mode: "counter" })
                              .includes(:option_group).order(:position, :id).to_a
    unpicked = product.option_groups.select { |g| g.active && g.must_pick? }
                      .find { |g| choices.none? { |c| c.option_group_id == g.id } }
    if unpicked
      redirect_back fallback_location: main_path, alert: "Elige #{unpicked.name} antes de agregarlo."
      return
    end
    too_many = choices.group_by(&:option_group).find { |og, picked| og.max_picks && picked.size > og.max_picks }&.first
    if too_many
      redirect_back fallback_location: main_path, alert: "En #{too_many.name} puedes elegir máximo #{too_many.max_picks}."
      return
    end
    counters    = counter_choices_for(product)
    if counters.nil?
      redirect_back fallback_location: main_path, alert: "Elige el sabor del extra antes de agregarlo."
      return
    end

    OrderItem.transaction do
      item = @order.order_items.create!(
        product: product,
        quantity: quantity,
        unit_price: @order.price_for(product),
        modifiers_price: 0,
        line_total: @order.price_for(product) * quantity,
        notes: notes
      )

      removables.each do |pi|
        item.removed_ingredients.create!(
          ingredient_id: pi.ingredient_id,
          ingredient_name: pi.ingredient.name
        )
      end

      extras.each do |pi|
        item.extras.create!(
          ingredient_id: pi.ingredient_id,
          ingredient_name: pi.ingredient.name,
          extra_price: @order.extra_for(pi.extra_price)
        )
      end

      # In "elegir varias" groups with included picks (Sandwich "Aderezo"),
      # the first pick is included and each one after it costs extra.
      picks = Hash.new(0)
      choices.each do |oc|
        og = oc.option_group
        item.chosen_options.create!(
          option_choice_id: oc.id,
          option_group_name: og.name,
          choice_name: oc.name,
          extra_price: @order.choice_extra_for(product, oc, og.pick_price(oc, picks[og.id]))
        )
        picks[og.id] += 1
      end

      counters.each do |oc, count|
        item.chosen_options.create!(
          option_choice_id: oc.id,
          option_group_name: oc.option_group.name,
          choice_name: oc.name,
          extra_price: @order.extra_for(oc.extra_price),
          quantity: count
        )
      end

      item.recalc_line_total!
      @order.recalc_total!
    end

    redirect_to main_path, notice: "#{product.name} agregado."
  end

  def update_item
    item = @order.order_items.find(params[:id])
    qty = params[:quantity].to_i
    if qty <= 0
      item.destroy
    else
      # Un premio es por 1 bebida: si cambian la cantidad, se quita.
      AppLink::Loyalty.remove_reward!(@order, item) if item.reward && qty != 1
      item.update!(quantity: qty)
      item.recalc_line_total!
    end
    @order.recalc_total!
    redirect_to main_path
  end

  def remove_item
    item = @order.order_items.find_by(id: params[:id])
    # Another iPad (or an old tab) may have already charged or removed it.
    unless item
      redirect_back fallback_location: pedido_path, alert: "Ese producto ya no estaba en el pedido. Revisa la lista de nuevo."
      return
    end

    item.destroy
    @order.recalc_total!
    redirect_back fallback_location: main_path, notice: "Artículo quitado."
  end

  def checkout
    if @order.order_items.empty?
      redirect_to main_path, alert: "El carrito está vacío."
      return
    end

    method = params[:payment_method].to_s
    if method == "transferencia"
      redirect_to pedido_path, alert: "Ya no se aceptan transferencias. Cobra con otro método." and return
    end
    method = nil unless Order::ACCEPTED_PAYMENT_METHODS.include?(method) || method == "dividido"

    extra = {}
    if method == "dividido"
      methods = Array(params[:split_methods]).map(&:to_s)
      amounts = Array(params[:split_amounts]).map { |a| (a.to_s.gsub(",", ".").to_d rescue 0.to_d) }
      splits = methods.zip(amounts)
                      .select { |m, a| Order::SPLIT_METHODS.include?(m) && a.to_d > 0 }
                      .map { |m, a| { "method" => m, "amount" => a.round(2).to_s } }
      if splits.size < 2
        redirect_to pedido_path, alert: "El pago dividido necesita al menos dos montos."
        return
      end
      paid = splits.sum { |s| s["amount"].to_d }
      if paid != @order.total.to_d
        diff = @order.total.to_d - paid
        msg = diff > 0 ? "Faltan $#{format('%.2f', diff)}" : "Sobran $#{format('%.2f', -diff)}"
        redirect_to pedido_path, alert: "#{msg}: los montos suman $#{format('%.2f', paid)} y el total es $#{format('%.2f', @order.total)}."
        return
      end
      extra = { payment_splits: splits }
    end

    if method == "efectivo" && params[:cash_received].present?
      cash = params[:cash_received].to_s.gsub(",", ".").to_d rescue 0.to_d
      if cash < @order.total.to_d
        redirect_to pedido_path, alert: "Faltan $#{format('%.2f', (@order.total.to_d - cash))}: te dieron $#{format('%.2f', cash)} y el total es $#{format('%.2f', @order.total)}."
        return
      end
      extra = { cash_received: cash }
    end

    if method == "dolares"
      usd_received = params[:usd_received].to_s.gsub(",", ".").to_d rescue 0.to_d
      usd_rate     = (params[:usd_rate].presence&.to_s&.gsub(",", ".")&.to_d rescue nil) ||
                     (Setting.get(:usd_rate) || 18.to_d)
      if usd_received <= 0 || usd_rate <= 0
        redirect_to pedido_path, alert: "Monto en dólares inválido."
        return
      end
      mxn_equiv = usd_received * usd_rate
      if mxn_equiv < @order.total.to_d
        redirect_to pedido_path, alert: "Faltan dólares: equivalen a $#{format('%.2f', mxn_equiv)} y el total es $#{format('%.2f', @order.total)}."
        return
      end
      extra = { usd_received: usd_received, usd_rate: usd_rate }
    end

    @order.complete!(payment_method: method, **extra)
    AppLink::Loyalty.after_sale(@order)

    label = @order.split_summary || method
    notice = "Pedido cobrado: $#{format("%.2f", @order.total)}#{label ? " (#{label})" : ""}."
    if method == "dolares" && @order.usd_change_mxn
      notice += " Cambio: $#{format('%.2f', @order.usd_change_mxn)} MXN."
    end
    if method == "efectivo" && @order.cash_received
      change = @order.cash_received.to_d - @order.total.to_d
      if change > 0
        notice += " Recibiste $#{format('%.2f', @order.cash_received)} · Cambio: $#{format('%.2f', change)}."
      end
    end
    redirect_to main_path, notice: notice
  rescue ActiveRecord::RecordInvalid => e
    redirect_to main_path, alert: "No se pudo cobrar: #{e.message}"
  end

  private

  MAX_COUNTER = 10

  def add_plain_item(product)
    OrderItem.transaction do
      item = @order.order_items.create!(
        product: product, quantity: 1, unit_price: @order.price_for(product),
        modifiers_price: 0, line_total: @order.price_for(product)
      )
      item.recalc_line_total!
      @order.recalc_total!
    end
  end

  # Counter groups arrive as counter_qty[group_id] = n and, when the group has
  # several choices (e.g. pump flavors), counter_choice[group_id] = choice id.
  # Returns [[choice, n], ...], or nil when a flavor is missing.
  def counter_choices_for(product)
    qtys = params.fetch(:counter_qty, {}).to_unsafe_h
    picks = params.fetch(:counter_choice, {}).to_unsafe_h
    groups = product.option_groups.where(selection_mode: "counter").includes(:option_choices)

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

  def set_order
    @order = current_order
  end
end
