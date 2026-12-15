module Inventory
  # Costeo PEPS (Diego, 14 dic): "los vasos que quedan con el precio que
  # teníamos, hasta que se acaben; luego se costea con el precio nuevo".
  #
  # Ingredient#apply_movement! llama a .record! dentro de su lock, así que
  # todo cambio de stock pasa por aquí:
  # - Entra (delta > 0): nuevo lote. Llegó mercancía con costo → precio
  #   pagado; lo demás (conteo que sobró, devolución, preparación) → precio
  #   de Matriz del momento. Si el stock venía en negativo, esa parte ya se
  #   había vendido sin lote y no queda en el lote.
  # - Sale (delta < 0): se saca del lote más viejo con algo y el movimiento
  #   guarda en unit_cost el precio promedio de lo que sacó. Si no alcanzan
  #   los lotes (stock negativo), lo que falta va al precio de Matriz.
  #   Una anulación de entrada saca primero de su propio lote.
  # Ganancias ya lee movement.unit_cost, así que la utilidad sale por lote.
  class Lots
    def self.record!(ingredient, movement)
      new(ingredient, movement).record!
    end

    def initialize(ingredient, movement)
      @ing = ingredient
      @mv = movement
      @delta = movement.quantity.to_d
    end

    def record!
      return if @delta.zero?
      @delta.positive? ? add_lot : draw
    end

    private

    def open_lots = @ing.cost_lots.open.fifo

    def add_lot
      target = [ @mv.stock_after.to_d, 0 ].max
      room = target - open_lots.sum(:remaining).to_d
      remaining = [ [ room, @delta ].min, 0 ].max
      @ing.cost_lots.create!(
        inventory_movement: @mv, origin: origin, supplier: @mv.supplier, received_at: @mv.created_at,
        quantity: @delta, remaining: remaining, unit_cost: lot_unit_cost, expires_on: @mv.expires_on,
        exhausted_at: (@mv.created_at unless remaining.positive?)
      )
    end

    def origin
      return "compra" if @mv.kind == "compra"
      CostLot::ORIGINS.key?(@mv.kind) ? @mv.kind : "ajuste"
    end

    def lot_unit_cost
      return (@mv.cost.to_d / @delta).round(6) if @mv.kind == "compra" && @mv.cost.to_d.positive?
      returned_cost || @ing.effective_unit_cost
    end

    # Devolución de una venta: regresa al precio con que salió.
    def returned_cost
      return nil unless @mv.kind == "devolucion" && @mv.order_id
      sold = InventoryMovement.where(order_id: @mv.order_id, ingredient_id: @ing.id, kind: "venta")
                              .where("quantity < 0").where("unit_cost > 0")
      qty = -sold.sum(:quantity).to_d
      return nil unless qty.positive?
      (sold.sum("quantity * unit_cost").to_d.abs / qty).round(6)
    end

    def draw
      need = -@delta
      total = 0.to_d
      lots_in_order.each do |lot|
        break unless need.positive?
        take = [ lot.remaining.to_d, need ].min
        next unless take.positive?
        left = lot.remaining.to_d - take
        lot.update_columns(remaining: left, exhausted_at: (@mv.created_at unless left.positive?), updated_at: Time.current)
        CostLotDraw.create!(cost_lot: lot, inventory_movement: @mv, quantity: take, unit_cost: lot.unit_cost,
                            created_at: @mv.created_at)
        total += take * lot.unit_cost.to_d
        need -= take
      end
      # Sin lote (stock en negativo): al precio de Matriz.
      total += need * @ing.effective_unit_cost if need.positive?
      @mv.update_columns(unit_cost: (total / -@delta).round(6))
    end

    def lots_in_order
      own = annulled_entry_lot
      rest = open_lots.to_a
      own ? [ own ] + (rest - [ own ]) : rest
    end

    def annulled_entry_lot
      return nil unless @mv.kind == "compra" && @mv.note.to_s.start_with?(InventoryMovement::ANNUL_NOTE)
      id = @mv.note[/#(\d+)/, 1].to_i
      @ing.cost_lots.open.find_by(inventory_movement_id: id)
    end
  end
end
