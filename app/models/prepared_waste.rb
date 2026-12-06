# Sándwiches preparados que no se vendieron: bajan del contador de preparados
# y quedan como merma a su costo. Los insumos ya salieron al prepararlos.
class PreparedWaste < ApplicationRecord
  belongs_to :product
  belongs_to :user

  validates :quantity, numericality: { only_integer: true, greater_than: 0, message: "Escribe cuántos van a merma" }

  def apply!
    transaction do
      product.with_lock do
        if product.stock.to_i < quantity
          raise ArgumentError, "Solo hay #{product.stock} #{product.name.downcase} preparados"
        end
        self.value = (Production.unit_cost(product) * quantity).round(2)
        save!
        product.update!(stock: product.stock.to_i - quantity)
      end
    end
    self
  end
end
