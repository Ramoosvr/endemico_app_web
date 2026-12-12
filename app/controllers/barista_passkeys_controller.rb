# Ajustes > Baristas > Face ID: QR de alta para el celular de la barista y sus Face ID registrados.
class BaristaPasskeysController < ApplicationController
  before_action :require_admin!
  before_action :load_barista

  def show
    @passkeys = @barista.passkeys.order(:created_at).to_a
    # Un solo Face ID por barista: el QR de alta solo aparece si todavía no tiene uno.
    @svg = Attendance::QrToken.svg(alta_faceid_url(t: Attendance::QrToken.enroll_token(@barista))) if @passkeys.empty?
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
