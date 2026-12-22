# "Regresar al proveedor" (en Merma): lo registra quien esté en la barra.
class SupplierReturnsController < ApplicationController
  before_action :require_admin!, only: :annul

  def create
    r = SupplierReturn.new(ingredient: SupplierReturn.returnable.find { |i| i.id == params[:ingredient_id].to_i },
                           user: current_user, quantity: Integer(params[:quantity].to_s, exception: false),
                           handed_to: params[:handed_to])
    if r.register!
      BuroCredito.returned(r)
      redirect_to merma_path, notice: "Devolución registrada: #{r.label} a #{r.supplier}. No cuenta como merma."
    else
      redirect_to merma_path, alert: r.errors.full_messages.join(". ")
    end
  end

  def resolve
    r = SupplierReturn.find(params[:id])
    if r.resolve!(how: params[:how].to_s, by: current_user)
      extra = r.resolution == "repuesto" ? "Las piezas nuevas ya están en el stock; no las registres en Llegó mercancía." : "Anota el dinero en Proveedores, en el pago de #{r.supplier}."
      redirect_to merma_path, notice: "#{r.label}: #{r.status_label.downcase}. #{extra}"
    else
      redirect_to merma_path, alert: "Esa devolución ya no está pendiente."
    end
  end

  def annul
    r = SupplierReturn.find(params[:id])
    if r.annul!(by: current_user)
      redirect_to merma_path, notice: "Devolución anulada: #{r.label} regresó al stock."
    else
      redirect_to merma_path, alert: "Solo se puede anular una devolución pendiente."
    end
  end
end
