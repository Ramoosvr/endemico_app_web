# Producción por lote: "Sandwich × 8". Descuenta del stock de insumos lo que
# llevan 8 sandwiches (receta con las opciones de inicio) y suma 8 al stock
# del producto. Al venderlo ya no se descuentan insumos (Order#complete!).
class Production < ApplicationRecord
  MAX_QUANTITY = 200

  belongs_to :product
  belongs_to :user
  belongs_to :annulled_by_user, class_name: "User", optional: true

  validates :quantity, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_QUANTITY }
  validate :product_is_batch, on: :create

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  def annulled? = annulled_at.present?

  # Saves and applies it: ingredients out, product stock in.
  def apply!
    transaction do
      save!
      Costing::RecipeCost.new(product).amounts.each do |ingredient, amount|
        used = amount.to_d * quantity
        next unless used.positive?
        ingredient.apply_movement!(-used, kind: "produccion", user: user, note: note_text)
      end
      product.with_lock { product.update!(stock: product.stock.to_i + quantity) }
    end
    self
  end

  # Undoes a production made by mistake, only while those pieces are still
  # in stock (not sold).
  def annul!(by:)
    raise ArgumentError, "Esta producción ya se anuló" if annulled?
    transaction do
      product.with_lock do
        if product.stock.to_i < quantity
          raise ArgumentError, "Ya se vendieron: solo quedan #{product.stock} de #{product.name} y la producción fue de #{quantity}"
        end
        product.update!(stock: product.stock.to_i - quantity)
      end
      InventoryMovement.where(kind: "produccion").where("quantity < 0 AND note LIKE ?", "Producción ##{id}:%")
                       .includes(:ingredient).each do |m|
        m.ingredient.apply_movement!(-m.quantity.to_d, kind: "produccion", user: by, note: "Anulación de #{note_text}")
      end
      update!(annulled_at: Time.current, annulled_by_user: by)
    end
  end

  def note_text
    "Producción ##{id}: #{product.name} × #{quantity}"
  end

  private

  def product_is_batch
    errors.add(:base, "#{product&.name || 'Ese producto'} no se produce por lote") unless product&.batch_production?
  end
end
