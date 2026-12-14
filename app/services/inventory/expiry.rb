module Inventory
  # "Por caducar" en Almacén. El POS no sabe qué paquete exacto se usó, así
  # que supone que primero se gasta lo más viejo: el stock de hoy son las
  # entradas más nuevas. De cada entrada con caducidad estima cuánto queda.
  # Solo lee; lo que pasa con cada entrada lo guarda AlmacenController.
  class Expiry
    WINDOW_DAYS = 3
    Lot = Struct.new(:entry, :ingredient, :left, :expires_on, keyword_init: true) do
      def days_left(today = Date.current) = (expires_on - today).to_i
      def value = (left * ingredient.effective_unit_cost.to_d).round(2)
    end

    def self.upcoming(today: Date.current, days: WINDOW_DAYS) = new(today: today, days: days).call

    def initialize(today: Date.current, days: WINDOW_DAYS)
      @today = today
      @limit = today + days
    end

    # Entradas que vencen en los próximos días (o ya vencieron) y de las que
    # probablemente todavía queda algo, la más urgente primero.
    def call
      annulled = InventoryMovement.annulled_entrada_ids
      due = InventoryMovement.where(kind: "compra").where("quantity > 0").where(expiry_handled_at: nil)
                             .where.not(id: annulled).where(expires_on: ..@limit)
      ids = due.distinct.pluck(:ingredient_id)
      return [] if ids.empty?

      Ingredient.active.where(id: ids).flat_map { |ing| lots_for(ing, annulled) }
                .select { |lot| lot.expires_on <= @limit && lot.left.positive? }
                .sort_by { |lot| [ lot.expires_on, -lot.value ] }
    end

    # Reparte el stock de hoy entre las entradas, de la más nueva a la más vieja.
    def lots_for(ing, annulled)
      remaining = ing.stock.to_d
      return [] unless remaining.positive?
      entries = ing.inventory_movements.where(kind: "compra").where("quantity > 0").where(expiry_handled_at: nil)
                   .where.not(id: annulled).order(created_at: :desc, id: :desc).limit(50)
      lots = []
      entries.each do |e|
        break if remaining <= 0
        left = [ e.quantity.to_d, remaining ].min
        remaining -= left
        lots << Lot.new(entry: e, ingredient: ing, left: left, expires_on: e.expires_on) if e.expires_on
      end
      lots
    end
  end
end
