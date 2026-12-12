# Ajustes > Baristas > Face ID: QR de alta para el celular de la barista y sus Face ID registrados.
class BaristaPasskeysController < ApplicationController
  before_action :require_admin!
  before_action :load_barista

  def show
    @svg = Attendance::QrToken.svg(alta_faceid_url(t: Attendance::QrToken.enroll_token(@barista)))
    @passkeys = @barista.passkeys.order(:created_at).to_a
  end

  def destroy
    @barista.passkeys.find(params[:passkey_id]).destroy!
    redirect_to barista_faceid_path(@barista), notice: "Face ID quitado. Ese celular ya no puede checar."
  end

  private

  def load_barista
    @barista = Barista.find(params[:id])
  end
end
