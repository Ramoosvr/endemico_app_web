module Costing
  # Cost of each sold order item, priced with the Matriz unit prices.
  #
  # - "venta":  the item has its inventory movements (everything the sale took
  #             out: coffee, milk, cup, protein, extra aderezo…). Each movement
  #             keeps the unit cost of that day; older ones (before the cost was
  #             saved) use today's cost.
  # - "receta": no movements (sold before Matriz was connected, or the
  #             deduction failed): today's Matriz recipe for the same options.
  # - "sin_receta": the product has no recipe in Matriz, so we don't know.
  class ItemCosts
    Result = Struct.new(:cost, :source, keyword_init: true)

    attr_reader :zero_cost_ingredients

    def self.for(items)
      new(items).call
    end

    def initialize(items)
      @items = items.to_a
      @zero_cost_ingredients = Set.new
    end

    def call
      movements = InventoryMovement.where(order_item_id: @items.map(&:id), kind: "venta")
                                   .includes(:ingredient).group_by(&:order_item_id)
      @items.to_h { |item| [ item.id, cost_for(item, movements[item.id]) ] }
    end

    private

    def cost_for(item, movements)
      # Deducted from the old per-product list, not from a Matriz recipe.
      return Result.new(cost: 0.to_d, source: "sin_receta") if item.inventory_status == "sin_receta"

      if movements.present?
        cost = movements.sum(0.to_d) do |m|
          unit = m.unit_cost || m.ingredient.effective_unit_cost
          note_zero(m.ingredient, unit)
          -m.quantity.to_d * unit.to_d
        end
        return Result.new(cost: cost, source: "venta")
      end

      deduction = Inventory::Deduction.for(item)
      amounts = deduction.amounts
      return Result.new(cost: 0.to_d, source: "sin_receta") if amounts.empty? || deduction.status == "sin_receta"

      cost = amounts.sum(0.to_d) do |ing, amount|
        note_zero(ing, ing.effective_unit_cost)
        amount.to_d * ing.effective_unit_cost
      end
      Result.new(cost: cost, source: "receta")
    rescue StandardError => e
      Rails.logger.error("[ganancias] item #{item.id}: #{e.class}: #{e.message}")
      Result.new(cost: 0.to_d, source: "sin_receta")
    end

    def note_zero(ingredient, unit)
      @zero_cost_ingredients << ingredient.name if ingredient && unit.to_d.zero?
    end
  end
end
