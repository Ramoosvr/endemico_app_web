# Diego (14/12): el Iced matcha se puede hacer con agua normal o con agua de
# coco, en la misma cantidad (200 ml).
# - Grupo nuevo "Agua" en el Iced matcha, antes de Endulzante: "Agua normal"
#   (preseleccionada) o "Agua de coco" (+$10, como las leches vegetales).
# - "Agua de coco" descuenta 200 ml de ALI-36 "Agua de coco orgánica" (la de
#   garrafa en ml; la embotellada POS-211 se vende por pieza). El agua normal
#   no descuenta nada, como hoy (en Matriz "Agua" es NO DESCONTAR).
# - Si ALI-36 llega a 0, la opción sale "agotado" sola (OptionChoice#available).
# - En Matriz › Equivalencias va la fila
#   opcion | Agua: Agua de coco | ALI-36 | | | 200 | Iced matcha
#   para que "Actualizar recetas" la deje igual.
# Solo agrega filas; no toca ventas, pagos ni inventario.
class AddCoconutWaterToIcedMatcha < ActiveRecord::Migration[8.1]
  PRODUCT = "Iced matcha".freeze
  GROUP = "Agua".freeze
  COCONUT_WATER = "ALI-36".freeze
  ML = 200
  EXTRA_PRICE = 10

  def up
    product_id = select_value("SELECT id FROM products WHERE LOWER(TRIM(name)) = #{quote(PRODUCT.downcase)} AND active = 1")
    unless product_id
      say "No hay un producto activo \"#{PRODUCT}\"; no se cambió nada"
      return
    end
    if select_value("SELECT 1 FROM option_groups WHERE product_id = #{product_id} AND active = 1 AND LOWER(TRIM(name)) = 'agua'")
      say "El #{PRODUCT} ya tiene grupo Agua; no se cambió nada"
      return
    end

    group_id = insert(<<~SQL)
      INSERT INTO option_groups (product_id, name, required, selection_mode, position, active, preselect_first, created_at, updated_at)
      VALUES (#{product_id}, #{quote(GROUP)}, 1, 'single', 20, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL

    execute <<~SQL
      INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
      VALUES (#{group_id}, 'Agua normal', 0, 1, 0, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL
    coconut_id = insert(<<~SQL)
      INSERT INTO option_choices (option_group_id, name, extra_price, default_selected, position, available, active, created_at, updated_at)
      VALUES (#{group_id}, 'Agua de coco', #{EXTRA_PRICE}, 0, 1, 1, 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
    SQL

    ing_id = select_value("SELECT id FROM ingredients WHERE external_id = #{quote(COCONUT_WATER)} AND archived_at IS NULL")
    if ing_id
      execute <<~SQL
        INSERT INTO option_choice_ingredients (option_choice_id, ingredient_id, quantity_per_unit, created_at, updated_at)
        VALUES (#{coconut_id}, #{ing_id}, #{ML}, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      SQL
    else
      say "Insumo #{COCONUT_WATER} no existe; \"Agua de coco\" queda sin descontar"
    end
  end

  # Apaga el grupo (no se borra: puede tener ventas).
  def down
    product_id = select_value("SELECT id FROM products WHERE LOWER(TRIM(name)) = #{quote(PRODUCT.downcase)}")
    return unless product_id

    execute "UPDATE option_groups SET active = 0, updated_at = CURRENT_TIMESTAMP " \
            "WHERE product_id = #{product_id} AND active = 1 AND name = #{quote(GROUP)}"
  end
end
