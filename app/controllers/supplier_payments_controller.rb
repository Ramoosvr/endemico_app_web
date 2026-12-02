# Baristas and admins record what they paid to a supplier.
class SupplierPaymentsController < ApplicationController
  def index
    @payment = SupplierPayment.new
    load_lists
  end

  def create
    @payment = current_user.supplier_payments.new(
      description: params.dig(:supplier_payment, :description).to_s.strip,
      amount: params.dig(:supplier_payment, :amount).to_s.tr(",", ".").presence
    )
    photo = params.dig(:supplier_payment, :photo)
    @payment.photo.attach(photo) if photo.present?

    if @payment.save
      redirect_to proveedores_path, notice: "Pago registrado: $#{format('%.2f', @payment.amount)} · #{@payment.description}."
    else
      load_lists
      flash.now[:alert] = @payment.errors.full_messages.join(". ")
      render :index, status: :unprocessable_entity
    end
  end

  private

  def load_lists
    today = Time.current.all_day
    @today_total = SupplierPayment.where(created_at: today).sum(:amount)
    @today_count = SupplierPayment.where(created_at: today).count
    @payments = SupplierPayment.recent.includes(:user, photo_attachment: :blob).limit(40)
  end
end
