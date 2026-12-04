# Baristas and admins record what they paid to a supplier.
class SupplierPaymentsController < ApplicationController
  def index
    @payment = SupplierPayment.new
    load_lists
  end

  def create
    @payment = current_user.supplier_payments.new(
      supplier: params.dig(:supplier_payment, :supplier).to_s.squish,
      paid_with: params.dig(:supplier_payment, :paid_with).to_s,
      description: params.dig(:supplier_payment, :description).to_s.strip,
      amount: params.dig(:supplier_payment, :amount).to_s.tr(",", ".").presence
    )
    photo = params.dig(:supplier_payment, :photo)
    @payment.photo.attach(photo) if photo.present?

    if @payment.save
      sobres =
        if @payment.envelope_week then " Se descontó de los sobres de la semana #{EnvelopeWeek.new(@payment.envelope_week).label}."
        elsif @payment.paid_with == "efectivo" then " Se descontará de las ventas del turno en el cierre."
        else ""
        end
      redirect_to proveedores_path, notice: "Pago registrado: $#{format('%.2f', @payment.amount)} a #{@payment.supplier} (#{@payment.paid_with_label.downcase}).#{sobres}"
    else
      load_lists
      flash.now[:alert] = @payment.errors.full_messages.join(". ")
      render :index, status: :unprocessable_entity
    end
  end

  private

  def load_lists
    today = SupplierPayment.where(created_at: Time.current.all_day)
    @today_total = today.sum(:amount)
    @today_count = today.count
    @today_cash = today.where(paid_with: "efectivo").sum(:amount)
    @today_envelopes = today.where(paid_with: "sobres").sum(:amount)
    @week = EnvelopeWeek.current
    @suppliers = SupplierPayment.known_suppliers
    @payments = SupplierPayment.recent.includes(:user, photo_attachment: :blob).limit(40)
  end
end
