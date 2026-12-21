module Inventory
  # Diego (14 dic): el precio de Matriz se actualiza solo con cada llegada,
  # al último precio pagado. Candado: si brinca más de 50% (casi siempre un
  # error al capturar, como paquetes escritos como piezas) no se cambia y se
  # queda en "Diferencias de precio" para que un admin lo apruebe.
  #
  # El POS guarda el precio nuevo y lo pone en pending_package_price; la
  # sincronización se lo pide a la hoja (PRECIO = precio por unidad × CANTIDAD)
  # y mientras la hoja no lo traiga, no pisa el precio del POS.
  class MatrizPrice
    MAX_JUMP = 0.5
    TOLERANCE = 0.02
    GIVE_UP_AFTER = 1.day

    def self.after_arrival!(movement) = new(movement).after_arrival!
    def self.approve!(movement, user) = new(movement).apply!(review_by: user)

    def initialize(movement)
      @mv = movement
      @ing = movement.ingredient
    end

    def after_arrival!
      return unless updatable?
      matriz = @mv.unit_cost.to_d
      return if matriz.positive? && ((paid / matriz) - 1).abs <= TOLERANCE
      return if matriz.positive? && ((paid / matriz) - 1).abs > MAX_JUMP
      apply!(review_by: nil)
    end

    def apply!(review_by:)
      return false unless updatable?
      package = (paid * units_per_price).round(2)
      @ing.update_columns(package_price: package, unit_cost: paid.round(6), cost_per_unit: paid.round(2),
                          pending_package_price: package, pending_price_at: Time.current, updated_at: Time.current)
      @mv.update_columns(price_review: "actualizar_matriz", price_reviewed_at: Time.current,
                         price_reviewed_by_id: review_by&.id)
      refresh_costs
      true
    end

    private

    def refresh_costs
      Costing::RecipeCost.refresh_all!
    rescue StandardError => e
      Rails.logger.error("[matriz precio] costos de productos: #{e.class}: #{e.message}")
    end

    def paid = @mv.cost.to_d / @mv.quantity.to_d

    # Cuántas unidades cubre el PRECIO de la hoja. En gramos y mililitros es
    # CANTIDAD (12,000 ml por $285), pero en desechables la hoja divide entre
    # PAQUETE (1 pza × 1,000 por $2,500). Se toma de lo que la hoja ya trae
    # (precio ÷ precio unitario: CANTIDAD o CANTIDAD × PAQUETE, lo que quede más cerca) para no escribir el precio de una pieza donde
    # va el del millar (21 dic: vasos a $0.002).
    def units_per_price
      size = @ing.package_size.to_d
      price = @ing.package_price.to_d
      unit = @ing.unit_cost.to_d
      by_pack = size * @ing.package_count.to_d
      return size unless price.positive? && unit.positive? && by_pack.positive?
      implied = price / unit
      (implied - by_pack).abs < (implied - size).abs ? by_pack : size
    end

    def updatable?
      @mv.kind == "compra" && @mv.quantity.to_d.positive? && @mv.cost.to_d.positive? &&
        @ing.external_id.present? && @ing.package_size.to_d.positive?
    end
  end
end
