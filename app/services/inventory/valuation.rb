module Inventory
  # Money view of the stock since the initial load from Matriz, always at
  # today's unit cost (what each insumo costs us, never the sale price).
  # Everything is read from inventory_movements:
  #   initial     - stock right after the first "carga_inicial" batch
  #   sales       - what orders and pruebas used (refunds that went back to stock
  #                 are subtracted; refunds already prepared count as merma)
  #   merma       - merma recorded in Stock, plus prepared refunds
  #   adjustments - physical counts (Matriz or the Stock form), signed
  #   entries     - "Llegó producto" and insumos loaded after the first batch
  #   unrecorded  - stock changes with no movement behind them (should be 0)
  class Valuation
    LOAD_WINDOW = 1.hour

    Summary = Struct.new(:loaded_at, :initial, :sales, :merma, :adjustments, :entries,
                         :current, :unrecorded, keyword_init: true)

    def self.call(ingredients = Ingredient.active.to_a)
      new(ingredients).call
    end

    def initialize(ingredients)
      @ingredients = ingredients.index_by(&:id)
    end

    def call
      current = @ingredients.values.sum(0.to_d) { |i| i.stock.to_d * i.effective_unit_cost }
      movements = InventoryMovement.where(ingredient_id: @ingredients.keys)
      loaded_at = movements.where(kind: "carga_inicial").minimum(:created_at)
      unless loaded_at
        return Summary.new(current: current, initial: 0.to_d, sales: 0.to_d, merma: 0.to_d,
                           adjustments: 0.to_d, entries: 0.to_d, unrecorded: 0.to_d)
      end

      batch = movements.where(kind: "carga_inicial", created_at: loaded_at..(loaded_at + LOAD_WINDOW))
      # Last stock_after per insumo inside the first batch (ordered by id).
      initial = batch.order(:id).pluck(:ingredient_id, :stock_after).to_h
                     .sum(0.to_d) { |id, after| after.to_d * cost(id) }

      by_kind = Hash.new(0.to_d)
      movements.where(created_at: loaded_at..).where.not(id: batch.select(:id))
               .group(:ingredient_id, :kind).sum(:quantity)
               .each { |(id, kind), qty| by_kind[kind] += qty.to_d * cost(id) }

      prepared_refunds = Merma.from_refunds.where(ingredient_id: @ingredients.keys, created_at: loaded_at..)
                              .group(:ingredient_id).sum(:amount)
                              .sum(0.to_d) { |id, amount| amount.to_d * cost(id) }

      sales   = -(by_kind["venta"] + by_kind["devolucion"] + by_kind["produccion"] + by_kind["prueba"]) - prepared_refunds
      merma   = -by_kind["merma"] + prepared_refunds
      adjust  = by_kind["ajuste"]
      entries = by_kind["compra"] + by_kind["carga_inicial"] + by_kind["devolucion_proveedor"]

      Summary.new(
        loaded_at: loaded_at, initial: initial, sales: sales, merma: merma,
        adjustments: adjust, entries: entries, current: current,
        unrecorded: current - (initial - sales - merma + adjust + entries)
      )
    end

    private

    def cost(id)
      @ingredients[id]&.effective_unit_cost || 0.to_d
    end
  end
end
