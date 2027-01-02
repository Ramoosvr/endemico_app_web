# El corte ya pagado de un proveedor a consigna. La cuenta la hace
# ConsignmentAccount; aquí queda guardada tal como se pagó.
class ConsignmentCut < ApplicationRecord
  belongs_to :user
  belongs_to :supplier_payment

  def supplier_key = SupplierPayment.normalize(supplier)

  # El último corte vigente del proveedor: es el único que se puede anular.
  def latest?
    later = self.class.where("id > ?", id).includes(:supplier_payment).select { |c| c.supplier_key == supplier_key }
    later.none? { |c| !c.supplier_payment.annulled? }
  end

  # Al anular el pago, las piezas de cada entrega vuelven a quedar sin pagar.
  def release!
    lines.flat_map { |l| l["allocations"] }.each do |id, qty|
      InventoryMovement.where(id: id).update_all([ "consignment_settled_qty = consignment_settled_qty - ?", qty.to_d ])
    end
  end

  # [nombre, "8 pza", importe] de lo pagado, para Paco y el historial.
  def rows
    lines.map { |l| [ l["name"], l["sold"] ? "#{ConsignmentAccount.fmt(l['sold'])} #{l['unit']}" : "—", l["amount"].to_d ] }
  end

  def summary = rows.map { |name, qty, _| qty == "—" ? name : "#{qty} #{name}" }.join(", ")
end
