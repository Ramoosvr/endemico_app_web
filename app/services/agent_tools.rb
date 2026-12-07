module AgentTools
  module_function

  def definitions
    [
      {
        name: "get_ingredients",
        description: "Devuelve el catálogo completo de insumos con stock actual, mínimo, precio por unidad, proveedor y estado (debajo del mínimo).",
        input_schema: {
          type: "object",
          properties: {},
          required: []
        }
      },
      {
        name: "get_stock_analysis",
        description: "Corre el analizador de stock: consumo promedio diario, consumo por día de semana (lunes a domingo), días restantes por insumo al ritmo actual, y lista de compra sugerida para cubrir N días. Úsalo para decidir qué comprar y cuándo.",
        input_schema: {
          type: "object",
          properties: {
            weeks: {
              type: "integer",
              description: "Cuántas semanas hacia atrás usar para calcular promedios. Default 6, max 26.",
              minimum: 1,
              maximum: 26
            }
          },
          required: []
        }
      },
      {
        name: "get_sales_summary",
        description: "Resumen de ventas agregadas: total facturado, pedidos, productos vendidos. Permite agrupar por período.",
        input_schema: {
          type: "object",
          properties: {
            period: {
              type: "string",
              enum: [ "day", "week", "month" ],
              description: "Agrupamiento del período."
            },
            date: {
              type: "string",
              description: "Fecha de referencia en formato YYYY-MM-DD. Default: hoy."
            }
          },
          required: [ "period" ]
        }
      },
      {
        name: "get_recent_orders",
        description: "Lista los últimos pedidos cobrados con sus artículos, cantidades y totales. Útil para revisar qué se está vendiendo últimamente.",
        input_schema: {
          type: "object",
          properties: {
            limit: { type: "integer", description: "Cuántos pedidos. Default 10, max 50.", minimum: 1, maximum: 50 }
          },
          required: []
        }
      },
      {
        name: "get_shopping_list",
        description: "Lista de lo que hay que pedir: insumos en su mínimo o abajo, o que no alcanzan para los días de cobertura, con su tienda, cuánto hay, cuánto se usa al día (consumo real de las últimas 4 semanas) y cuánto pedir (redondeado a paquetes). Úsala para '¿qué hay que pedir?' o '¿qué compro en Costco?'.",
        input_schema: {
          type: "object",
          properties: {
            tienda: { type: "string", description: "Filtrar por tienda (ej. Costco). Opcional." },
            solo_minimo: { type: "boolean", description: "true = solo los que ya están en su mínimo o abajo. Default false." }
          },
          required: []
        }
      },
      {
        name: "get_weekly_forecast",
        description: "Estimado de venta de esta semana (lunes a domingo): estimado por día con el promedio de cada día de las últimas 8 semanas, lo vendido hasta hoy, proyección al domingo, y unidades por producto en una semana normal.",
        input_schema: { type: "object", properties: {}, required: [] }
      },
      {
        name: "get_settings",
        description: "Devuelve la configuración operativa actual: días de cobertura, día de compra, umbral de alerta, datos del proveedor. Úsala si necesitas saber bajo qué reglas opera el negocio.",
        input_schema: { type: "object", properties: {}, required: [] }
      }
    ]
  end

  def run(name, args)
    case name
    when "get_ingredients"     then get_ingredients
    when "get_stock_analysis"  then get_stock_analysis(args)
    when "get_sales_summary"   then get_sales_summary(args)
    when "get_recent_orders"   then get_recent_orders(args)
    when "get_settings"        then get_settings
    when "get_shopping_list"   then get_shopping_list(args)
    when "get_weekly_forecast" then get_weekly_forecast
    else { error: "Herramienta desconocida: #{name}" }
    end
  rescue => e
    { error: e.message, error_class: e.class.name }
  end

  def get_shopping_list(args)
    tienda = args["tienda"].to_s.strip.downcase
    only_min = args["solo_minimo"] == true
    daily = Inventory::Usage.daily
    rows = Ingredient.active.order(:supplier, :name).filter_map do |ing|
      next if tienda.present? && !ing.supplier.to_s.downcase.include?(tienda)
      at_min = ing.min_stock.to_d.positive? && ing.stock.to_d <= ing.min_stock.to_d
      next if only_min && !at_min
      sug = Inventory::Usage.order_suggestion(ing, per_day: daily[ing.id].to_d)
      next unless at_min || sug
      {
        insumo: ing.name, tienda: ing.supplier.presence || "sin tienda", unidad: ing.unit,
        hay: ing.stock.to_f, minimo: ing.min_stock.to_f, en_minimo: at_min,
        uso_diario: daily[ing.id].to_f.round(2),
        pedir: sug && sug[:quantity].to_f, paquetes: sug && sug[:packages]
      }
    end
    { dias_cobertura: Setting.get(:coverage_days).to_i, total: rows.size, insumos: rows }
  end

  def get_weekly_forecast
    f = Metrics::WeeklyForecast.new.call
    {
      semana: "#{f[:days].first[:date]} a #{f[:days].last[:date]}",
      semanas_de_historial: f[:history_weeks],
      estimado_semana: f[:estimate].to_f, vendido_hasta_hoy: f[:actual].to_f, proyeccion_domingo: f[:projected].to_f,
      dias: f[:days].map { |d| { dia: d[:name], fecha: d[:date].to_s, estimado: d[:estimate].to_f, real: d[:actual].to_f } },
      productos: f[:products].first(20).map { |r| { producto: r[:product].name, por_semana: r[:estimate].to_f, esta_semana: r[:actual] } }
    }
  end

  def get_ingredients
    ings = Ingredient.ordered.map do |ing|
      {
        id: ing.id,
        name: ing.name,
        unit: ing.unit,
        stock: ing.stock.to_f,
        min_stock: ing.min_stock.to_f,
        cost_per_unit: ing.cost_per_unit.to_f,
        supplier: ing.supplier,
        below_min: ing.below_min?
      }
    end
    { count: ings.size, ingredients: ings }
  end

  def get_stock_analysis(args)
    weeks = (args["weeks"] || 6).to_i.clamp(1, 26)
    result = StockAnalyzer.call(weeks: weeks)
    rows = result[:rows].map do |r|
      ing = r[:ingredient]
      {
        ingredient: ing.name,
        unit: ing.unit,
        stock: ing.stock.to_f,
        min_stock: ing.min_stock.to_f,
        total_consumed: r[:total_consumed],
        avg_daily: r[:avg_daily],
        weekday_avg: r[:weekday_avg].transform_keys { |k| StockAnalyzer::WEEKDAYS[k] },
        days_remaining: r[:days_remaining],
        status: r[:status],
        suggested_buy_qty: r[:suggested_buy_qty],
        suggested_buy_cost: r[:suggested_buy_cost]
      }
    end
    {
      weeks_analyzed: result[:weeks],
      coverage_days_target: result[:coverage_days],
      total_shopping_cost: result[:global][:total_cost],
      ingredients_to_buy: result[:global][:needs_buy],
      ingredients_in_alert: result[:global][:alerts],
      rows: rows
    }
  end

  def get_sales_summary(args)
    period = args["period"] || "day"
    date   = (Date.parse(args["date"]) rescue Date.current)
    range  = case period
    when "week"  then date.beginning_of_week.beginning_of_day..date.end_of_week.end_of_day
    when "month" then date.beginning_of_month.beginning_of_day..date.end_of_month.end_of_day
    else              date.beginning_of_day..date.end_of_day
    end

    orders = Order.completed.where(completed_at: range).includes(order_items: :product)

    top = Hash.new { |h, k| h[k] = { name: nil, qty: 0, revenue: 0.to_d } }
    kinds = Hash.new(0.to_d)
    total_items = 0

    orders.each do |o|
      o.order_items.each do |it|
        top[it.product_id][:name] = it.product.name
        top[it.product_id][:qty]  += it.quantity
        top[it.product_id][:revenue] += it.line_total
        kinds[it.product.kind] += it.line_total
        total_items += it.quantity.to_i
      end
    end

    {
      period: period,
      range_from: range.first.iso8601,
      range_to:   range.last.iso8601,
      orders: orders.size,
      total_revenue: orders.sum(&:total).to_f,
      total_items: total_items,
      revenue_by_kind: kinds.transform_values(&:to_f),
      top_products: top.values.sort_by { |r| -r[:qty] }.first(10).map { |r| r.merge(revenue: r[:revenue].to_f) }
    }
  end

  def get_recent_orders(args)
    limit = (args["limit"] || 10).to_i.clamp(1, 50)
    orders = Order.completed.order(completed_at: :desc).limit(limit).includes(:user, order_items: :product)
    {
      count: orders.size,
      orders: orders.map do |o|
        {
          id: o.id,
          at: o.completed_at.iso8601,
          cashier: o.user&.name,
          total: o.total.to_f,
          items: o.order_items.map { |it| { product: it.product.name, qty: it.quantity, line_total: it.line_total.to_f } }
        }
      end
    }
  end

  def get_settings
    s = Setting.all_with_defaults
    {
      coverage_days: s["coverage_days"].to_i,
      purchase_day: s["purchase_day"],
      alert_threshold_percent: s["alert_threshold_percent"].to_i,
      supplier_name: s["supplier_name"],
      supplier_whatsapp_configured: s["supplier_whatsapp"].to_s.present?,
      ai_model: s["ai_model"]
    }
  end
end
