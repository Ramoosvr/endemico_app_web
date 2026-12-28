class CartsController < ApplicationController
  before_action :tab_still_open
  before_action :set_order
  before_action :save_customer_from_payment, only: :checkout

  def show
    redirect_to main_path
  end

  # "Abrir cuenta" (desde Pedido) o corregir el nombre (desde Main). En una venta
  # de un solo pago el nombre llega con el cobro: save_customer_from_payment.
  def set_name
    opening = params[:tab] == "1" && !@order.staff? && !@order.tab?
    name = params[:customer_name].to_s.strip.presence
    if name.nil? && (opening || @order.tab?)
      redirect_to (opening ? pedido_path : main_path), alert: "La cuenta necesita el nombre del cliente." and return
    end
    if opening && @order.order_items.empty?
      redirect_to main_path, alert: "Agrega productos antes de abrir la cuenta." and return
    end
    attrs = { customer_name: name }
    attrs[:service_mode] = params[:service_mode] if !@order.staff? && Order::SERVICE_MODES.key?(params[:service_mode])
    attrs[:tab] = true if opening
    @order.update!(attrs)

    if opening
      enter_tab(@order)
      redirect_to pedido_path, notice: "Cuenta de #{name} abierta. Falta mandarla a barra."
    else
      redirect_to @order.staff? ? baristas_path : main_path
    end
  end

  def add_item
    product = Product.find(params[:product_id])
    notes = params[:notes].to_s.strip.presence
    qty = [ params[:quantity].to_i, 1 ].max
    free_left = Orders::StaffAllowance.remaining_for(@order)
    # Barista que pide más de lo que le queda gratis: una línea gratis y otra al costo.
    if free_left.positive? && qty > free_left && Orders::StaffAllowance.eligible?(product)
      Orders::AddItem.call(order: @order, product: product, params: params.merge(quantity: free_left), notes: notes)
      Orders::AddItem.call(order: @order, product: product, params: params.merge(quantity: qty - free_left), notes: notes)
    else
      Orders::AddItem.call(order: @order, product: product, params: params, notes: notes)
    end
    Orders::StaffAllowance.apply!(@order)
    redirect_to main_path, notice: "#{product.name} agregado."
  rescue Orders::AddItem::Invalid => e
    redirect_back fallback_location: main_path, alert: e.message
  end

  def update_item
    item = @order.order_items.find(params[:id])
    if item.sent_at
      redirect_to pedido_path, alert: "Ese producto ya se mandó a barra. Quítalo desde el pedido." and return
    end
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
    Orders::StaffAllowance.apply!(@order)
    forget_customer_if_empty
    redirect_to main_path
  end

  def remove_item
    item = @order.order_items.find_by(id: params[:id])
    # Another iPad (or an old tab) may have already charged or removed it.
    unless item
      redirect_back fallback_location: pedido_path, alert: "Ese producto ya no estaba en el pedido. Revisa la lista de nuevo."
      return
    end

    if item.sent_at
      redirect_to pedido_path, alert: "Ese producto ya se mandó a barra. Quítalo con su botón para saber si se preparó." and return
    end

    item.destroy
    @order.recalc_total!
    Orders::StaffAllowance.apply!(@order)
    forget_customer_if_empty
    redirect_back fallback_location: main_path, notice: "Artículo quitado."
  end

  # Promo navideña que trae el cliente en su captura (una por ticket).
  def set_promo
    code = params[:promo].to_s
    if @order.staff? || !Orders::ChristmasPromo.active? || !Orders::ChristmasPromo.valid?(code)
      redirect_to pedido_path, alert: "Esa promo no se puede usar en este pedido." and return
    end
    @order.update!(promo: code)
    @order.recalc_total!
    result = Orders::ChristmasPromo.evaluate(@order)
    msg = "🎄 #{Orders::ChristmasPromo.label(code)} en el pedido."
    if result.ok?
      redirect_to pedido_path, notice: msg
    else
      redirect_to pedido_path, alert: "#{msg} Falta: #{result.missing}"
    end
  end

  def remove_promo
    @order.update!(promo: nil)
    @order.recalc_total!
    redirect_to pedido_path, notice: "Se quitó la promo navideña."
  end

  def checkout
    if @order.order_items.empty?
      redirect_to main_path, alert: "El carrito está vacío."
      return
    end

    if (blocker = @order.promo_blocker)
      redirect_to pedido_path, alert: blocker and return
    end

    if @order.staff?
      if @order.barista.nil?
        redirect_to baristas_path, alert: "Elige quién eres antes de cobrar." and return
      end
      # Otra barista pudo haber cobrado mientras tanto: recalcula lo gratis.
      before = @order.total.to_d
      Orders::StaffAllowance.apply!(@order)
      if @order.total.to_d != before
        redirect_to pedido_path, alert: "Cambió lo que te queda gratis hoy. Revisa el total: $#{format('%.2f', @order.total)}." and return
      end
    end

    method = params[:payment_method].to_s
    if @order.staff? && @order.total.to_d.zero?
      @order.complete!(payment_method: "cortesía")
      redirect_to baristas_path, notice: "Cortesía registrada para #{@order.barista.name}." and return
    end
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

  # El cliente se arrepintió y el pedido quedó vacío: que el siguiente no herede
  # su nombre ni se cobre sin preguntar.
  def forget_customer_if_empty
    return if @order.staff? || @order.tab? || @order.order_items.exists?
    @order.update!(customer_name: nil, service_mode: nil)
  end

  def set_order
    @order = current_order
  end
end
