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
