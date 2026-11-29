# Una sola vez (28 nov 2026). Entre 2:34 PM y el regreso a main, live corrió una
# versión vieja que descontaba con la lista vieja de ingredientes por producto,
# sin dejar movimientos. Este script, por cada venta de ese rato:
#   1. devuelve lo que descontó la versión vieja (movimiento "ajuste"),
#   2. descuenta con las recetas de Matriz (movimientos "venta", como siempre).
# Es idempotente: salta los productos que ya tienen movimientos de venta.
# Uso:  bin/rails runner script/corregir_ventas_28nov.rb          (solo muestra)
#       APLICAR=1 bin/rails runner script/corregir_ventas_28nov.rb (aplica)
aplicar = ENV["APLICAR"] == "1"
desde = Time.utc(2026, 11, 28, 21, 34, 6)
hasta = ENV["HASTA"] ? Time.zone.parse(ENV["HASTA"]) : Time.current
light = Ingredient.active.find_by!(name: "Leche deslactosada light")
nota = "Corrección 28 nov: devolver descuento de la versión vieja"

orders = Order.where(status: "completed", completed_at: desde..hasta).order(:completed_at)
puts "#{aplicar ? 'APLICANDO' : 'SOLO MOSTRANDO'} · #{orders.count} ventas"

orders.each do |order|
  order.order_items.each do |item|
    if InventoryMovement.where(order_item_id: item.id, kind: "venta").exists?
      puts "  ##{order.id} #{item.product.name}: ya tiene movimientos, se salta"
      next
    end

    viejo = Hash.new(0.to_d)
    quitados = item.removed_ingredients.map(&:ingredient_id)
    extras = item.extras.map(&:ingredient_id)
    item.product.product_ingredients.each do |pi|
      next if pi.quantity_per_unit.to_d.zero?
      incluido = pi.default_included? ? !quitados.include?(pi.ingredient_id) : extras.include?(pi.ingredient_id)
      viejo[pi.ingredient] += pi.quantity_per_unit.to_d * item.quantity if incluido
    end
    item.chosen_options.each do |cop|
      cop.option_choice&.option_choice_ingredients&.each do |oci|
        viejo[oci.ingredient] += oci.quantity_per_unit.to_d * item.quantity unless oci.quantity_per_unit.to_d.zero?
      end
    end
    # La versión vieja mostraba "Deslactosada" (opción ya desactivada, sin insumo):
    # se descuenta como Leche deslactosada light, la única deslactosada del inventario.
    item.chosen_options.each do |cop|
      ch = cop.option_choice
      next unless ch && ch.ingredient_id.nil? && cop.option_group_name.to_s.strip.casecmp?("Leche") && ch.name.to_s.strip.casecmp?("Deslactosada")
      ch.ingredient = light
    end
    nuevo = Inventory::Deduction.for(item)

    puts "  ##{order.id} #{item.product.name}"
    puts "     devolver: #{viejo.map { |i, q| "#{i.name} +#{q.to_f}" }.join(', ').presence || '-'}"
    puts "     descontar: #{nuevo.amounts.map { |i, q| "#{i.name} -#{q.to_f}" }.join(', ').presence || '-'} (#{nuevo.status})"
    next unless aplicar

    ActiveRecord::Base.transaction do
      viejo.each do |ing, q|
        ing.apply_movement!(q, kind: "ajuste", order: order, order_item: item, user: order.user, note: nota) if q.positive?
      end
      order.send(:consume_ingredients_for, item)
    end
  end
end
