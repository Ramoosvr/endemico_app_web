# Procesos > Checador (en el iPad): QR que cambia cada 30 s y quién ha checado hoy.
class ChecadorController < ApplicationController
  include ProcesosHelper

  def show
    @svg = qr_svg
    @punches = today_punches
  end

  # El iPad lo pide cada 25 s: QR nuevo y lista actualizada.
  def poll
    render json: { svg: qr_svg, list: render_to_string(partial: "checador/list", locals: { punches: today_punches }, formats: :html) }
  end

  private

  def qr_svg
    Attendance::QrToken.svg(checar_url(t: Attendance::QrToken.punch_token))
  end

  def today_punches
    AttendancePunch.includes(:barista).where(day: Date.current).chronological.to_a
  end
end
