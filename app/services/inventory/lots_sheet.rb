module Inventory
  # Pestaña "Costo por lote" de Matriz (solo lectura, la llena el POS).
  # La hoja manda la versión que ya tiene; solo se mandan los renglones
  # cuando algo cambió, para no reescribir la pestaña cada minuto.
  class LotsSheet
    HEADERS = [ "Código", "Insumo", "Unidad", "Fecha de llegada", "Proveedor", "Origen", "Llegó", "Queda",
                "Precio por unidad", "Valor que queda", "Caduca", "Estado", "Se acabó" ].freeze

    def self.version
      [ CostLot.count, CostLot.maximum(:updated_at)&.to_i, Ingredient.maximum(:updated_at)&.to_i ].join("-")
    end

    def self.response_for(sheet_version)
      v = version
      return { lotes_version: v } if sheet_version.to_s == v
      { lotes_version: v, lotes: [ HEADERS ] + rows }
    end

    # Columna "FECHA DE CADUCIDAD" de Inventario: la caducidad más próxima de
    # lo que queda (lotes con algo). Vacía si nada de lo que queda caduca.
    def self.expiry_by_code
      soonest = CostLot.open.where.not(expires_on: nil).group(:ingredient_id).minimum(:expires_on)
      Ingredient.active.where.not(external_id: nil).pluck(:id, :external_id).map do |id, cod|
        { cod: cod, fecha: soonest[id]&.strftime("%d/%m/%Y").to_s }
      end
    end

    def self.rows
      lots = CostLot.includes(:ingredient).order(received_at: :desc, id: :desc).to_a
      in_use = lots.select { |l| l.remaining.to_d.positive? }.group_by(&:ingredient_id)
                   .transform_values { |ls| ls.min_by { |l| [ l.received_at, l.id ] }.id }
      lots.map do |l|
        ing = l.ingredient
        [ ing.external_id.to_s, ing.name, ing.unit, day(l.received_at), l.supplier.to_s, l.origin_label,
          l.quantity.to_f, l.remaining.to_f, l.unit_cost.to_f.round(4), l.value_left.to_f,
          l.expires_on ? l.expires_on.strftime("%d/%m/%Y") : "", l.status(in_use[l.ingredient_id]),
          l.exhausted_at ? day(l.exhausted_at) : "" ]
      end
    end

    def self.day(t) = t.in_time_zone.strftime("%d/%m/%Y %H:%M")
  end
end
