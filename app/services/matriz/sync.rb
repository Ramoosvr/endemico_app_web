module Matriz
  # Applies what the Apps Script in the "Matriz" sheet sends, and answers with
  # the POS stock so the sheet can mirror it. Every part is validated; a bad
  # row is reported and skipped, never applied half-way, and never stops sales.
  #
  # Payload (all keys optional):
  #   inventario: [{ cod, articulo, marca, cantidad, unidad, paquete, precio,
  #                  precio_unitario, stock, stock_unidad, donde_comprar,
  #                  minimo, seccion, seccion_pos, pos }]
  #   recetas:    [{ producto, tamano, insumo, cantidad, elegido_en }]
  #   opciones:   [{ producto, grupo, opcion, insumo, cantidad }]
  #   conteos:    [{ cod, stock }]   # STOCK typed by hand in the sheet
  #   recetario + equivalencias: raw grids of those tabs, sent only after
  #               someone presses "Actualizar recetas" in the POS.
  class Sync
    REQUEST_KEY = "matriz_recetas_pedidas_at".freeze
    RESULT_KEY  = "matriz_recetas_resultado".freeze

    def self.request_recipes!
      Setting.set(REQUEST_KEY, Time.current.iso8601)
    end

    def self.recipes_requested?
      Setting.find_by(key: REQUEST_KEY)&.value.present?
    end

    def self.last_recipe_result
      raw = Setting.find_by(key: RESULT_KEY)&.value
      raw.present? ? JSON.parse(raw) : nil
    rescue JSON::ParserError
      nil
    end

    UNIT_MAP = {
      "gr" => "g", "g" => "g", "grs" => "g", "gramos" => "g",
      "kg" => "kg", "ml" => "ml", "l" => "l", "lt" => "l", "litro" => "l",
      "pza" => "pza", "pz" => "pza", "pieza" => "pza", "piezas" => "pza", "pzas" => "pza", "paquete" => "pza"
    }.freeze
    # A sheet read that comes back with fewer rows than this is treated as
    # broken: nothing is archived.
    MIN_ROWS_TO_ARCHIVE = 20
    TODAS = %w[todas todos * ""].freeze

    attr_reader :errors, :notes

    def initialize(payload, user: nil)
      @payload = payload.to_h.deep_stringify_keys
      @user = user
      @errors = []
      @notes = []
    end

    # Diego (11/12): Matriz manda el CATÁLOGO (insumos nuevos, nombre, marca,
    # unidad, presentación, precio, tienda, sección) y el POS manda el STOCK.
    # El stock de un insumo que ya existe nunca se toma de la hoja; solo los
    # conteos escritos en la hoja se aplican si Ajustes → "Conteos desde
    # Matriz" está prendido.
    def self.inventory_from_matriz?
      Setting.get("matriz_inventario")
    end

    def call
      sync_inventory if @payload["inventario"].present?
      apply_counts   if @payload["conteos"].present? && self.class.inventory_from_matriz?
      sync_recetario if @payload["recetario"].present?
      sync_recipes   if @payload["recetas"].present?
      sync_options   if @payload["opciones"].present?
      refresh_product_costs
      self
    end

    def response
      nuevos = new_for_sheet
      {
        ok: errors.empty?,
        errores: errors,
        avisos: notes,
        stock: Ingredient.active.where.not(external_id: nil).map { |i| { cod: i.external_id, stock: i.stock.to_f } },
        nuevos: nuevos,
        precios: Ingredient.active.where.not(pending_package_price: nil).where.not(external_id: nil)
                           .map { |i| { cod: i.external_id, precio: i.pending_package_price.to_f } },
        caducidades: Inventory::LotsSheet.expiry_by_code,
        **Inventory::LotsSheet.response_for(@payload["lotes_version"]),
        pedir_recetas: self.class.recipes_requested?,
        hora: Time.current.iso8601
      }
    end

    private

    # Prices or recipes may have changed: the "Costo" of every product with a
    # recipe follows Matriz. Never blocks the sync.
    def refresh_product_costs
      return unless %w[inventario recetario recetas opciones].any? { |k| @payload[k].present? }
      Costing::RecipeCost.refresh_all!
    rescue StandardError => e
      Rails.logger.error("[matriz] costos de productos: #{e.class}: #{e.message}")
    end

    # ---------- Inventario ----------

    # El COD manda: cada renglón de la hoja es el insumo con ese código.
    # - Código nuevo: se crea el insumo con el STOCK escrito en la hoja (solo
    #   esa primera vez; después el stock se maneja en el POS).
    # - Código de un insumo activo: se actualiza su catálogo, nunca su stock.
    # - Código de un insumo ARCHIVADO con el mismo nombre: se archivó a
    #   propósito en el POS (Panqué de limón), se deja como está.
    # - Código de un insumo ARCHIVADO con otro nombre: el código se reusó para
    #   otro producto. El viejo se queda archivado con sus ventas y su
    #   historial (su código pasa a "POL-03-ANT-129") y se crea uno nuevo.
    def sync_inventory
      rows = Array(@payload["inventario"]).map { |r| r.to_h }
      seen = []
      updated = []
      now = Time.current
      rows.each_with_index do |row, idx|
        cod  = row["cod"].to_s.strip
        name = row["articulo"].to_s.strip
        next if name.blank?
        if cod.blank?
          errors << "Inventario: \"#{name}\" no tiene COD."
          next
        end

        ing = Ingredient.find_by(external_id: cod)
        if ing&.archived?
          next if same_name?(ing.name, name)
          set_aside!(ing)
          ing = nil
        end
        ing ||= Ingredient.active.where(external_id: nil).find_by("LOWER(name) = ?", name.downcase) ||
                Ingredient.new(external_id: cod)

        clash = Ingredient.active.where.not(id: ing.id).find_by("LOWER(name) = ?", name.downcase)
        if clash
          errors << "Inventario: el nombre \"#{name}\" está repetido (#{cod} y #{clash.external_id})."
          next
        end

        first_time = ing.new_record? || !ing.inventory_movements.exists?
        unit = unit_for(present_unit(row["stock_unidad"]) || row["unidad"])
        keep_pos_price = waiting_for_price?(ing, row)
        ing.assign_attributes(
          external_id: cod,
          name: name,
          brand: row["marca"].to_s.strip.presence,
          unit: unit,
          package_size: number(row["cantidad"]),
          package_unit: row["unidad"].to_s.strip.presence,
          package_count: number(row["paquete"]),
          package_price: number(row["precio"]),
          unit_cost: number(row["precio_unitario"]),
          cost_per_unit: (number(row["precio_unitario"]) || 0).round(2),
          supplier: row["donde_comprar"].to_s.strip.presence,
          section: row["seccion"].to_s.strip.presence,
          section_position: row["seccion_pos"].to_i,
          position: row["pos"].presence&.to_i || idx,
          archived_at: nil,
          matriz_seen_at: now
        )
        # PEPS (14 dic): el POS le pidió a la hoja su último precio pagado;
        # mientras la hoja no lo traiga, se queda el precio del POS.
        ing.restore_attributes(%i[package_price unit_cost cost_per_unit]) if keep_pos_price
        # Diego (12/12): el mínimo se pone en Matriz (MINIMO EN STOCK). Celda
        # vacía = sin mínimo. Sin la columna en la hoja no se toca.
        ing.min_stock = [ number(row["minimo"]) || 0, 0 ].max if row.key?("minimo")
        # Diego (18/12): URGENTE se marca en Matriz ("Sí"/"X"). Celda vacía = no.
        ing.urgent = yes?(row["urgente"]) if row.key?("urgente")
        ing.category ||= "otros"
        changes = ing.new_record? ? [] : ing.changes_to_save.keys - %w[matriz_seen_at position section_position updated_at]

        Ingredient.transaction do
          ing.save!
          if first_time
            initial = number(row["stock"]) || 0
            delta = initial - ing.stock.to_d
            ing.apply_movement!(delta, kind: "carga_inicial", user: @user,
                                note: "Stock inicial tomado de Matriz: #{initial}")
            notes << "Insumo nuevo de Matriz: #{cod} #{name} (#{format_qty(initial)} #{ing.unit})."
          end
        end
        updated << cod if changes.any? && !first_time
        seen << ing.id
      rescue ActiveRecord::RecordInvalid => e
        errors << "Inventario: \"#{name}\": #{e.record.errors.full_messages.to_sentence}."
      end

      notes << "Catálogo de Matriz actualizado en #{updated.size} insumo(s): #{updated.first(15).join(', ')}#{'…' if updated.size > 15}." if updated.any?
      listed = rows.map { |r| r["cod"].to_s.strip }.reject(&:blank?)
      archive_missing(seen, listed) if rows.size >= MIN_ROWS_TO_ARCHIVE
    end

    YES = %w[SI X TRUE 1 URGENTE].freeze

    def yes?(value)
      return value if value == true || value == false
      YES.include?(I18n.transliterate(value.to_s).strip.upcase)
    end

    # true = la hoja todavía no trae el precio que le pidió el POS.
    def waiting_for_price?(ing, row)
      pending = ing.pending_package_price
      return false if pending.nil? || ing.new_record?
      if (number(row["precio"]).to_d - pending.to_d).abs < 0.01
        ing.pending_package_price = nil
        ing.pending_price_at = nil
        return false
      end
      if ing.pending_price_at && ing.pending_price_at < Inventory::MatrizPrice::GIVE_UP_AFTER.ago
        errors << "Precio: #{ing.external_id} #{ing.name} no se pudo escribir en Matriz (¿falta actualizar el script?); se queda el de la hoja."
        ing.pending_package_price = nil
        ing.pending_price_at = nil
        return false
      end
      true
    end

    def same_name?(a, b)
      I18n.transliterate(a.to_s).strip.downcase == I18n.transliterate(b.to_s).strip.downcase
    end

    # El insumo viejo conserva sus ventas y movimientos; solo suelta el código
    # (y el nombre, si estorba) para que la hoja pueda usarlo.
    def set_aside!(ing)
      old_cod = ing.external_id
      ing.update_columns(external_id: "#{old_cod}-ANT-#{ing.id}", updated_at: Time.current)
      notes << "El código #{old_cod} era de \"#{ing.name}\" (archivado): se queda con sus ventas como #{ing.external_id}."
    end

    def format_qty(n)
      n.to_d == n.to_d.to_i ? n.to_i.to_s : n.to_f.to_s
    end

    # Insumos que ya no están en la hoja se archivan (nunca se borran).
    # Los creados en el POS que la hoja todavía no pega se respetan.
    def archive_missing(seen_ids, listed_codes)
      scope = Ingredient.active.where.not(id: seen_ids)
                        .where("external_id IS NULL OR external_id NOT IN (?)", listed_codes.presence || [ "" ])
                        .where.not(created_in_pos: true, matriz_seen_at: nil)
      count = scope.count
      return if count.zero?
      names = scope.limit(10).pluck(:name)
      scope.update_all(archived_at: Time.current)
      notes << "#{count} insumo(s) ya no están en Matriz y quedaron archivados (no se borran): #{names.join(', ')}."
    end

    def apply_counts
      Array(@payload["conteos"]).each do |row|
        cod = row["cod"].to_s.strip
        value = number(row["stock"])
        ing = Ingredient.active.find_by(external_id: cod)
        if ing.nil? || value.nil?
          errors << "Conteo: no se pudo aplicar #{cod.presence || "(sin COD)"} = #{row["stock"]}."
          next
        end
        delta = value - ing.stock.to_d
        next if delta.zero?
        ing.apply_movement!(delta, kind: "ajuste", user: @user, note: "Conteo escrito en Matriz: #{value}")
      end
    end

    # ---------- Recetario (cards) ----------

    def sync_recetario
      before = errors.size
      parser = RecetarioParser.new(@payload["recetario"], @payload["equivalencias"]).call
      errors.concat(parser.errors)
      notes.concat(parser.notes)
      @payload["recetas"] = parser.recipes
      @payload["opciones"] = parser.options if parser.options.any?
      sync_recipes if parser.recipes.any?
      sync_options if parser.options.any?
      apply_total_costs(parser.costs) if parser.costs.any?
      sync_preparations(parser.preparations, parser.preparation_steps) if parser.preparations.any?
      Setting.find_by(key: REQUEST_KEY)&.destroy
      Setting.set(RESULT_KEY, {
        at: Time.current.iso8601,
        recetas: RecipeLine.distinct.count(:product_id),
        errores: errors.drop(before),
        avisos: notes
      }.to_json)
      @payload.delete("recetas")
      @payload.delete("opciones")
    end

    # ---------- Costo Total ----------

    # The "Costo Total" of each card is what a barista pays. A card for one
    # size (Latte 12oz) sets that size's cost; the product's cost is the
    # default size's (or the card without size, or the cheapest).
    def apply_total_costs(costs)
      updated = []
      costs.group_by { |r| r["producto"].to_s.strip.downcase }.each_value do |rows|
        product = find_product(rows.first["producto"])
        next unless product
        size_group = product.option_groups.find(&:size?)
        default = size_group&.preselected_choice&.name.to_s.strip.downcase

        rows.select { |r| r["tamano"].present? }.each do |r|
          choice = size_group&.option_choices&.find { |c| c.name.to_s.strip.downcase == r["tamano"].to_s.strip.downcase }
          next unless choice
          cost = r["costo"].to_d.round(2)
          choice.update_column(:fixed_cost, cost) unless choice.fixed_cost.to_d == cost && choice.fixed_cost
          updated << "#{product.name} #{choice.name} $#{format('%.2f', cost)}"
        end

        row = rows.find { |r| r["tamano"].blank? } ||
              rows.find { |r| r["tamano"].to_s.strip.downcase == default } ||
              rows.min_by { |r| r["costo"].to_d }
        cost = row["costo"].to_d.round(2)
        updated << "#{product.name} $#{format('%.2f', cost)}" if rows.none? { |r| r["tamano"].present? }
        next if product.fixed_cost.to_d == cost && product.cost.to_d == cost
        product.update_columns(fixed_cost: cost, cost: cost)
      end
      notes << "Costo Total cargado (#{updated.size}): #{updated.join(', ')}." if updated.any?
    end

    # ---------- Preparaciones (aderezos) ----------

    # Each prepared insumo (aderezo, cold brew) gets its per-gram/ml recipe and
    # the steps from its card; one with a problem keeps the one it had.
    def sync_preparations(rows, steps = {})
      done = []
      rows.group_by { |r| r["salida"].to_s.strip.downcase }.each_value do |lines|
        label = lines.first["salida"].to_s.strip
        output = find_ingredient(label)
        unless output
          errors << "Preparación · #{lines.first["tarjeta"]}: el insumo \"#{label}\" no existe en el POS."
          next
        end
        problems = []
        built = lines.each_with_index.map do |r, i|
          ing = find_ingredient(r["insumo"])
          problems << "insumo \"#{r["insumo"]}\" no existe" unless ing
          { ingredient: ing, quantity_per_gram: r["por_gramo"].to_d, position: i }
        end
        if problems.any?
          errors << "Preparación · #{lines.first["tarjeta"]}: #{problems.uniq.to_sentence}. Se dejó la receta anterior."
          next
        end
        PreparationLine.transaction do
          PreparationLine.where(output_ingredient_id: output.id).delete_all
          built.each { |attrs| PreparationLine.create!(attrs.merge(output_ingredient_id: output.id)) }
          text = steps.find { |salida, _| salida.to_s.strip.casecmp?(label) }&.last.to_s.strip.presence
          output.update_columns(preparation_steps: text) if output.preparation_steps != text
        end
        done << "#{output.name} (#{built.size} insumos)"
      end
      notes << "Recetas de preparación: #{done.join(', ')}." if done.any?
    end

    # ---------- Recetas ----------

    def sync_recipes
      rows = Array(@payload["recetas"]).map(&:to_h).reject { |r| r["producto"].to_s.strip.blank? }
      by_product = rows.group_by { |r| r["producto"].to_s.strip.downcase }
      touched = []

      by_product.each_value do |lines|
        label = lines.first["producto"].to_s.strip
        product = find_product(label)
        unless product
          notes << "Recetario: \"#{label}\" no es un producto del POS, se ignora."
          next
        end
        touched << product.id

        problems = []
        built = lines.each_with_index.map do |r, i|
          ing = find_ingredient(r["insumo"])
          qty = number(r["cantidad"])
          size = r["tamano"].to_s.strip.presence
          slot = r["elegido_en"].to_s.strip.presence
          problems << "insumo \"#{r["insumo"]}\" no existe" unless ing
          problems << "cantidad \"#{r["cantidad"]}\" de #{r["insumo"]} no es válida" unless qty&.positive?
          problems << "tamaño \"#{size}\" no existe" if size && !product_sizes(product).include?(size.downcase)
          problems << "grupo \"#{slot}\" no existe" if slot && !product_groups(product).include?(slot.downcase)
          { ingredient: ing, quantity: qty, size: size, slot: slot, position: i }
        end

        if problems.any?
          errors << "Recetario · #{label}: #{problems.uniq.to_sentence}. Se dejó la receta anterior."
          next
        end

        RecipeLine.transaction do
          product.recipe_lines.delete_all
          built.each { |attrs| product.recipe_lines.create!(attrs.except(:card)) }
        end
      end

      # Products whose card disappeared from the sheet lose their recipe
      # (only when the sheet clearly came through: at least 5 products read).
      # Recipes made in the POS ("Venderlo en Main") stay.
      stale = RecipeLine.where.not(product_id: touched).where(from_pos: false)
      removed = stale.distinct.count(:product_id)
      if removed.positive? && touched.size >= 5
        stale.delete_all
        notes << "Se quitó la receta de #{removed} producto(s) que ya no están en Recetas POS."
      end
    end

    # ---------- Opciones ----------

    def sync_options
      rows = Array(@payload["opciones"]).map(&:to_h).reject { |r| r["grupo"].to_s.strip.blank? }
      slot_map  = {}   # option_choice_id => ingredient
      extra_map = Hash.new { |h, k| h[k] = {} } # option_choice_id => { ingredient => qty }
      specific  = {}   # option_choice_id => true once a product-specific rule applied

      # Rules for "todas" first, product-specific ones override.
      rows.sort_by { |r| TODAS.include?(r["producto"].to_s.strip.downcase) ? 0 : 1 }.each do |r|
        ing = find_ingredient(r["insumo"])
        unless ing
          errors << "Opciones: insumo \"#{r["insumo"]}\" no existe (#{r["grupo"]}: #{r["opcion"]})."
          next
        end
        qty = number(r["cantidad"])
        choices = matching_choices(r)
        if choices.empty?
          errors << "Opciones: no hay opción \"#{r["grupo"]}: #{r["opcion"]}\" en \"#{r["producto"]}\"."
          next
        end
        product_rule = !TODAS.include?(r["producto"].to_s.strip.downcase)
        choices.each do |choice|
          if product_rule && !specific[choice.id]
            slot_map.delete(choice.id)
            extra_map.delete(choice.id)
            specific[choice.id] = true
          end
          if qty&.positive?
            extra_map[choice.id][ing] = qty
          else
            slot_map[choice.id] = ing
          end
        end
      end
      return if errors.any? { |e| e.start_with?("Opciones") }

      OptionChoice.transaction do
        OptionChoice.where(active: true).includes(:ingredient).find_each do |choice|
          # A choice the sheet has no rule for keeps what was set in the POS
          # (Pan dulce → "Chocolatín", Sandwich · Aderezo → "Aderezo de ajo").
          next if !slot_map.key?(choice.id) && !extra_map.key?(choice.id)
          choice.update_columns(ingredient_id: slot_map[choice.id]&.id)
          wanted = extra_map.fetch(choice.id, {})
          # Only rows pointing to current (Matriz) ingredients are managed here;
          # links to archived ingredients are left as they were.
          choice.option_choice_ingredients.includes(:ingredient).each do |oci|
            next if oci.ingredient.nil? || oci.ingredient.archived?
            oci.destroy unless wanted.key?(oci.ingredient)
          end
          wanted.each do |ing, qty|
            oci = choice.option_choice_ingredients.find_or_initialize_by(ingredient: ing)
            oci.update!(quantity_per_unit: qty)
          end
        end
      end
    end

    # ---------- helpers ----------

    def matching_choices(r)
      products = if TODAS.include?(r["producto"].to_s.strip.downcase)
                   Product.active.to_a
      else
                   [ find_product(r["producto"]) ].compact
      end
      group = r["grupo"].to_s.strip.downcase
      option = r["opcion"].to_s.strip.downcase
      products.flat_map do |p|
        p.option_groups.select { |g| g.name.to_s.strip.downcase == group }
         .flat_map { |g| g.option_choices.select { |c| c.name.to_s.strip.downcase == option } }
      end
    end

    def find_product(name)
      key = name.to_s.strip.downcase
      @products ||= {}
      @products[key] ||= Product.where("LOWER(TRIM(name)) = ?", key).order(active: :desc, id: :desc).first
    end

    def product_sizes(product)
      product.option_groups.select(&:size?).flat_map(&:option_choices).map { |c| c.name.to_s.strip.downcase }
    end

    def product_groups(product)
      product.option_groups.map { |g| g.name.to_s.strip.downcase }
    end

    # Diego (12/12): una nota entre paréntesis en el Recetario, como
    # "Salsa Chocolate (alrededor)", no cambia el insumo que se descuenta.
    def find_ingredient(value)
      key = value.to_s.strip
      return nil if key.blank?
      found = lookup_ingredient(key)
      return found if found
      bare = key.gsub(/\s*\([^)]*\)/, "").squish
      lookup_ingredient(bare) if bare.present? && bare != key
    end

    def lookup_ingredient(key)
      Ingredient.active.find_by(external_id: key) ||
        Ingredient.active.find_by("LOWER(TRIM(name)) = ?", key.downcase)
    end

    def present_unit(raw)
      v = raw.to_s.strip
      v.present? && !%w[- —].include?(v) ? v : nil
    end

    def unit_for(raw)
      UNIT_MAP[raw.to_s.strip.downcase] || "pza"
    end

    # "$1,599.00" -> 1599.0 ; "-" / "" -> nil
    def number(raw)
      return raw.to_d if raw.is_a?(Numeric)
      s = raw.to_s.strip.delete("$").delete(",").delete(" ")
      return nil if s.blank? || s == "-" || s == "—"
      BigDecimal(s)
    rescue ArgumentError
      nil
    end

    # Creados en el POS: se mandan a la hoja hasta que aparecen en ella.
    def pos_only_ingredients
      Ingredient.active.where(created_in_pos: true).where.not(external_id: nil)
    end

    # Insumos creados en el POS que la hoja todavía no tiene. Solo se mandan
    # cuando su sección existe en la hoja: si no, el Apps Script los pegaba
    # al final (debajo de EQUIPO, que no lee) y los repetía cada minuto.
    # Sin la hoja en el payload (p. ej. el envío de recetas) no se manda nada.
    def new_for_sheet
      rows = Array(@payload["inventario"]).map(&:to_h)
      return [] if rows.empty?

      in_sheet = rows.map { |r| r["cod"].to_s.strip }.reject(&:blank?).to_set
      sections = rows.map { |r| r["seccion"].to_s.strip }.reject(&:blank?).uniq
      pos_only_ingredients.order(:id).filter_map do |ing|
        next if in_sheet.include?(ing.external_id)

        section = sections.find { |s| normalize_section(s) == normalize_section(ing.section) }
        if section.nil?
          errors << "Inventario: \"#{ing.name}\" (#{ing.external_id}) no tiene una sección de Matriz; elígela en Stock."
          next
        end
        serialize_new(ing).merge(seccion: section)
      end
    end

    def normalize_section(name)
      I18n.transliterate(name.to_s).strip.upcase
    end

    def serialize_new(i)
      {
        cod: i.external_id, articulo: i.name, marca: i.brand, cantidad: i.package_size&.to_f,
        unidad: i.package_unit.presence || i.unit, paquete: i.package_count&.to_f,
        precio: i.package_price&.to_f, precio_unitario: i.cost_per_unit.to_f,
        stock: i.stock.to_f, stock_unidad: i.unit, donde_comprar: i.supplier, seccion: i.section
      }
    end
  end
end
