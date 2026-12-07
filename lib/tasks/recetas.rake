namespace :recetas do
  desc "Lista qué insumos descuenta cada producto activo"
  task listar: :environment do
    fmt = ->(q) { q.nil? ? "" : (q == q.round ? q.to_i.to_s : q.round(2).to_s("F")) }
    RecipeReport.call.each do |e|
      p = e.product
      extra = p.batch_production? ? " · se prepara por lote" : ""
      puts "\n## #{p.name} [#{p.kind}#{p.subkind.present? ? "/#{p.subkind}" : ""}] — #{e.source}#{extra}"
      e.sizes.each do |size, lines|
        puts "  #{size}:"
        lines.each { |l| puts "    - #{l.ingredient}: #{fmt.(l.quantity)} #{l.unit}#{l.note ? " (#{l.note})" : ""}" }
      end
      next if e.options.empty?
      puts "  opciones:"
      e.options.each do |o|
        o.lines.each do |l|
          q = l.quantity ? "#{fmt.(l.quantity)} #{l.unit}" : "→"
          puts "    - #{o.group}: #{o.choice} #{q} #{l.ingredient}#{l.note ? " (#{l.note})" : ""}"
        end
      end
    end
  end
end

namespace :recetas do
  # Compara, venta por venta, lo que la receta dice que debe descontar contra
  # los movimientos de inventario que de verdad se registraron.
  # bin/rails "recetas:verificar[3]"  -> últimos 3 días (default)
  desc "Verifica que las ventas recientes sí descontaron sus insumos"
  task :verificar, [ :dias ] => :environment do |_, args|
    dias = (args[:dias] || 3).to_i
    fmt = ->(q) { q = q.to_d; q == q.round ? q.to_i.to_s : q.round(2).to_s("F") }
    items = OrderItem.joins(:order)
                     .where(orders: { status: "completed" })
                     .where("orders.completed_at >= ?", dias.days.ago)
                     .includes(:product, :removed_ingredients, :extras, :order,
                               chosen_options: { option_choice: [ :ingredient, { option_choice_ingredients: :ingredient } ] })
                     .order("orders.completed_at")
    movs = InventoryMovement.where(order_item_id: items.map(&:id), kind: "venta").includes(:ingredient).group_by(&:order_item_id)

    puts "Ventas cobradas de los últimos #{dias} días: #{items.map(&:order_id).uniq.size} pedidos, #{items.size} renglones"
    puts "Estado del descuento: #{items.group_by { |i| i.inventory_status.presence || '(vacío)' }.transform_values(&:size).inspect}"

    ok = 0
    problems = []
    items.each do |item|
      actual = Hash.new(0.to_d)
      Array(movs[item.id]).each { |m| actual[m.ingredient] += -m.quantity.to_d }
      label = "Pedido ##{item.order_id} #{item.order.completed_at.strftime('%d/%m %H:%M')} · #{item.quantity} × #{item.product.name}"
      opts = item.chosen_options.map { |c| "#{c.option_group_name}: #{c.choice_name}#{c.quantity.to_i > 1 ? " ×#{c.quantity}" : ''}" }
      label += " (#{opts.join(', ')})" if opts.any?

      if item.product.batch_production?
        # Sandwich: depende de si había preparados al venderlo; solo se revisa que haya movimiento.
        if actual.empty? then problems << "#{label}\n    sin ningún movimiento (sandwich, estado #{item.inventory_status})" else ok += 1 end
        next
      end

      expected = Inventory::Deduction.for(item).amounts.select { |_, v| v.positive? }
      diffs = (expected.keys | actual.keys).filter_map do |ing|
        e = expected.fetch(ing, 0.to_d); a = actual.fetch(ing, 0.to_d)
        next if (e - a).abs < 0.001
        "#{ing.name}: debía #{fmt.(e)} #{ing.unit}, descontó #{fmt.(a)}"
      end
      if diffs.empty? && expected.any?
        ok += 1
      else
        why = expected.empty? ? "la receta actual no descuenta nada" : diffs.join("; ")
        problems << "#{label} [estado: #{item.inventory_status}]\n    #{why}"
      end
    end

    puts "\n✔ Descontaron exactamente lo de la receta: #{ok} de #{items.size}"
    puts "✘ Con diferencias o sin descuento: #{problems.size}"
    puts "  (si la receta cambió después de la venta, también sale como diferencia)"
    problems.first(60).each { |p| puts "\n- #{p}" }
    puts "\n... y #{problems.size - 60} más" if problems.size > 60

    puts "\n== Detalle de las últimas 5 ventas =="
    items.last(5).each do |item|
      puts "\nPedido ##{item.order_id} · #{item.quantity} × #{item.product.name} " \
           "(#{item.chosen_options.map { |c| "#{c.option_group_name}: #{c.choice_name}" }.join(', ')})"
      Array(movs[item.id]).each do |m|
        puts "    - #{m.ingredient.name}: −#{fmt.(-m.quantity)} #{m.ingredient.unit} (quedan #{fmt.(m.stock_after)})"
      end
      puts "    (sin movimientos)" if movs[item.id].blank?
    end
  end
end
