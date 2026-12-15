module SalesReport
  # Revisión de que el POS esté descontando bien (solo lee, nunca corrige).
  # Cada punto regresa ok/aviso con el detalle para Diego.
  class Health
    Check = Struct.new(:ok, :title, :details, keyword_init: true)

    # Diferencia que se tolera entre lo que descontó una venta y lo que pide
    # la receta de hoy (redondeos de gramos/ml).
    TOLERANCE = 0.02
    MAX_DETAILS = 8
    STALE_SYNC = 2.hours

    attr_reader :from, :to

    def initialize(from, to, now: Time.current)
      @from = from
      @to = to
      @now = now
    end

    def call
      items = OrderItem.joins(:order)
                       .where(orders: { status: "completed", completed_at: from..to })
                       .includes(:order, :removed_ingredients, :extras,
                                 chosen_options: { option_choice: [ :ingredient, { option_choice_ingredients: :ingredient } ] },
                                 product: [ { recipe_lines: :ingredient }, { product_ingredients: :ingredient } ])
                       .to_a
      movements = InventoryMovement.where(order_item_id: items.map(&:id), kind: "venta")
                                   .group_by(&:order_item_id)
      [
        deduction_status(items, movements),
        recipe_match(items, movements),
        negative_stock,
        zero_cost(items),
        matriz_sync,
        recipe_update,
        corte,
        adjustments
      ].compact
    end

    private

    def check(ok, title, details = [])
      Check.new(ok: ok, title: title, details: Array(details).first(MAX_DETAILS) + extra(details))
    end

    def extra(details)
      rest = Array(details).size - MAX_DETAILS
      rest.positive? ? [ "… y #{rest} más" ] : []
    end

    # Cada pieza vendida dejó su descuento (o se sabe por qué no).
    def deduction_status(items, movements)
      bad = items.select { |i| i.inventory_status.in?(%w[sin_receta error]) }
      silent = items.select do |i|
        i.inventory_status == "ok" && i.product.recipe_lines.any? && movements[i.id].blank?
      end
      details = bad.group_by { |i| [ i.product.name, i.inventory_status ] }.map do |(name, status), list|
        "#{name}: #{list.sum { |i| i.quantity.to_i }} pza #{status == 'error' ? 'con error al descontar' : 'sin receta (no descontó nada)'}"
      end
      details += silent.group_by { |i| i.product.name }.map do |name, list|
        "#{name}: #{list.sum { |i| i.quantity.to_i }} pza con receta pero sin descuento"
      end
      total = items.sum { |i| i.quantity.to_i }
      if details.empty?
        check(true, "Las #{total} piezas vendidas descontaron inventario")
      else
        check(false, "Piezas que no descontaron inventario", details)
      end
    end

    # Vuelve a calcular cada venta con la receta de hoy y la compara con lo
    # que de verdad salió del inventario.
    def recipe_match(items, movements)
      diffs = Hash.new { |h, k| h[k] = { count: 0, lines: Set.new } }
      checked = 0
      recipe_changed = RecipeLine.where(product_id: items.map(&:product_id).uniq).group(:product_id).maximum(:updated_at)
      items.each do |item|
        next unless item.inventory_status == "ok" && movements[item.id].present?
        # Si la receta cambió después de la venta, no se puede comparar.
        changed = recipe_changed[item.product_id]
        next if changed && changed > movements[item.id].map(&:created_at).min
        checked += 1
        expected = Inventory::Deduction.for(item).amounts.transform_keys(&:id).transform_values(&:to_d)
        # Lo que salió de una marca alterna cuenta como su insumo principal.
        actual = movements[item.id].group_by { |m| main_ids[m.ingredient_id] || m.ingredient_id }
                                   .transform_values { |l| -l.sum { |m| m.quantity.to_d } }
        (expected.keys | actual.keys).each do |ing_id|
          e = expected.fetch(ing_id, 0.to_d)
          a = actual.fetch(ing_id, 0.to_d)
          # Insumo archivado después de la venta: la receta de hoy ya no lo
          # pide, pero en su momento sí se descontó bien (San Pellegrino 14/12).
          next if e.zero? && archived_ids.include?(ing_id)
          next if (e - a).abs <= [ e.abs, a.abs ].max * TOLERANCE
          name = Ingredient.find_by(id: ing_id)&.name || "insumo #{ing_id}"
          key = item.product.name
          diffs[key][:count] += 1
          diffs[key][:lines] << "#{name}: descontó #{fmt(a)}, la receta de hoy pide #{fmt(e)}"
        end
      end
      return check(true, "Las ventas descontaron lo que dice la receta (#{checked} revisadas)") if diffs.empty?

      details = diffs.map { |name, d| "#{name}: #{d[:lines].first(3).join('; ')}" }
      check(false, "Ventas que no descontaron igual que su receta", details)
    end

    def archived_ids
      @archived_ids ||= Ingredient.where.not(archived_at: nil).pluck(:id).to_set
    end

    def main_ids
      @main_ids ||= Ingredient.where.not(alternate_of_id: nil).pluck(:id, :alternate_of_id).to_h
    end

    def negative_stock
      list = Ingredient.active.where("stock < 0").order(:name)
      return check(true, "Ningún insumo en negativo") if list.empty?
      check(false, "Insumos con stock negativo (salió más de lo que había registrado: ventas o preparaciones)",
            list.map { |i| "#{i.name}: #{fmt(i.stock)} #{i.unit}" })
    end

    def zero_cost(items)
      costing = Costing::ItemCosts.new(items)
      costing.call
      names = costing.zero_cost_ingredients.to_a.sort
      return check(true, "Todos los insumos usados tienen costo en Matriz") if names.empty?
      check(false, "Insumos usados sin costo en Matriz (la utilidad sale más alta de lo real)", names)
    end

    def matriz_sync
      last = Ingredient.maximum(:matriz_seen_at)
      return check(false, "Matriz nunca se ha sincronizado con el POS") if last.nil?
      ago = ((@now - last) / 60).round
      text = ago < 120 ? "hace #{ago} min" : "hace #{(ago / 60.0).round(1)} h"
      ok = @now - last <= STALE_SYNC
      check(ok, ok ? "Matriz sincronizada (última vez #{text})" : "Matriz no se sincroniza desde #{last.in_time_zone.strftime('%d/%m %H:%M')} (#{text})")
    end

    def recipe_update
      result = Matriz::Sync.last_recipe_result
      return nil if result.nil?
      at = Time.zone.parse(result["at"].to_s) rescue nil
      when_text = at ? at.strftime("%d/%m %H:%M") : "—"
      errors = Array(result["errores"])
      return check(true, "Último \"Actualizar recetas\" (#{when_text}) sin errores") if errors.empty?
      check(false, "El último \"Actualizar recetas\" (#{when_text}) tuvo #{errors.size} error(es) de Matriz/Equivalencias", errors)
    end

    def corte
      cierres = CashCount.cierres.where(created_at: from..to).order(:created_at).includes(:user)
      return check(false, "No se hizo corte de salida") if cierres.empty?
      details = cierres.map do |c|
        status = c.cuadra? ? "cuadró" : "NO cuadró"
        line = "#{c.shift_label.split(' ').first} (#{c.created_at.in_time_zone.strftime('%H:%M')}, #{c.user&.name}): #{status}"
        line += " · #{c.notes.to_s.truncate(160)}" if !c.cuadra? && c.notes.present?
        line
      end
      check(cierres.all?(&:cuadra?), cierres.all?(&:cuadra?) ? "Corte de caja cuadró" : "Corte de caja con diferencia", details)
    end

    def adjustments
      list = InventoryMovement.where(kind: "ajuste", created_at: from..to).includes(:ingredient)
      return nil if list.empty?
      details = list.map { |m| "#{m.ingredient.name}: #{m.quantity.to_d.positive? ? '+' : ''}#{fmt(m.quantity)} · #{m.note.to_s.truncate(120)}" }
      check(true, "#{list.size} ajuste(s) manual(es) de inventario hoy", details)
    end

    def fmt(n)
      n = n.to_d
      n == n.round ? n.to_i.to_s : n.round(1).to_s
    end
  end
end
