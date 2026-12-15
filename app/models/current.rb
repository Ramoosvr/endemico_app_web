# Datos que viven solo durante una petición (o un job) y se borran solos al terminar.
class Current < ActiveSupport::CurrentAttributes
  # Opciones agotadas porque se acabó su insumo (ver OptionChoice.sold_out_ids).
  attribute :sold_out_choice_ids
  # Productos de pieza agotados (ver Product.sold_out_piece_ids).
  attribute :sold_out_product_ids
end
