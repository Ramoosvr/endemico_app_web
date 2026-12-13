# Lo que ve la barista en SU celular (sin iniciar sesión en el POS):
# - /checar?t=…     → escaneó el QR del iPad; confirma con Face ID y queda su entrada o salida.
# - /alta-faceid?t=… → un admin le mostró su QR de alta; registra el Face ID de su celular.
# Ambos QR van firmados y caducan, así que sin estar frente al iPad no se puede usar.
class ChecadasController < ApplicationController
  include WebauthnRelyingParty
  include ProcesosHelper

  skip_before_action :require_login

  # ── Checar entrada / salida ──
  def show
    @token = params[:t].to_s
    @valid = Attendance::QrToken.valid_punch?(@token)
  end

  def punch_options
    return render(json: { error: expired_msg }, status: :unprocessable_entity) unless Attendance::QrToken.valid_punch?(params[:t])

    options = relying_party.options_for_authentication(user_verification: "required")
    session[:punch_challenge] = options.challenge
    render json: options
  end

  def punch
    return render(json: { error: expired_msg }, status: :unprocessable_entity) unless Attendance::QrToken.valid_punch?(params[:t])

    challenge = session.delete(:punch_challenge)
    credential, passkey = relying_party.verify_authentication(
      params.require(:credential).to_unsafe_h, challenge, user_verification: true
    ) do |cred|
      BaristaPasskey.includes(:barista).find_by!(external_id: cred.id)
    end

    unless passkey.barista.active?
      return render(json: { error: "#{passkey.barista.name} está desactivada. Pide a un admin que la active." }, status: :unprocessable_entity)
    end

    passkey.update!(sign_count: credential.sign_count, last_used_at: Time.current)
    result = Attendance::Punch.call(barista: passkey.barista, passkey: passkey)
    ChecadorBot.punch(result)
    rec = result.punch
    render json: {
      name: passkey.barista.name,
      kind: rec.kind,
      time: rec.punched_at.strftime("%-l:%M %p").downcase,
      shift: ProcessTask.shift_name(rec.shift, rec.day),
      lead: result.lead_assigned
    }
  rescue Attendance::Punch::TooSoon
    render json: { error: "Ya checaste hace un momento. Si querías checar tu salida, espera 2 minutos." }, status: :unprocessable_entity
  rescue ActiveRecord::RecordNotFound
    render json: { error: "Este celular no tiene Face ID dado de alta. Pide a un admin tu QR de alta." }, status: :unprocessable_entity
  rescue WebAuthn::Error => e
    Rails.logger.warn("[checador] WebAuthn falló: #{e.class}: #{e.message}")
    render json: { error: "No se pudo confirmar tu Face ID. Intenta otra vez." }, status: :unprocessable_entity
  end

  # ── Alta de Face ID ──
  def enroll
    @token = params[:t].to_s
    @barista = Attendance::QrToken.barista_for_enroll(@token)
  end

  def enroll_options
    barista = Attendance::QrToken.barista_for_enroll(params[:t])
    return render(json: { error: "Este QR de alta ya caducó. Pide uno nuevo." }, status: :unprocessable_entity) if barista.nil?
    return render(json: { error: already_enrolled_msg(barista) }, status: :unprocessable_entity) if barista.passkeys.exists?

    # Se excluyen los Face ID de TODAS las baristas: un celular que ya tiene el de alguien
    # no puede registrar otro, así nadie guarda en su teléfono el Face ID de una compañera.
    options = relying_party.options_for_registration(
      user: { id: barista.webauthn_handle!, name: barista.name, display_name: "#{barista.name} · Endémico" },
      exclude: BaristaPasskey.pluck(:external_id),
      authenticator_selection: { resident_key: "required", user_verification: "required" }
    )
    session[:enroll_challenge] = options.challenge
    render json: options
  end

  def enroll_create
    barista = Attendance::QrToken.barista_for_enroll(params[:t])
    return render(json: { error: "Este QR de alta ya caducó. Pide uno nuevo." }, status: :unprocessable_entity) if barista.nil?
    return render(json: { error: already_enrolled_msg(barista) }, status: :unprocessable_entity) if barista.passkeys.exists?

    challenge = session.delete(:enroll_challenge)
    credential = relying_party.verify_registration(
      params.require(:credential).to_unsafe_h, challenge, user_verification: true
    )
    barista.passkeys.create!(
      external_id: credential.id, public_key: credential.public_key, sign_count: credential.sign_count,
      device_label: device_label
    )
    render json: { name: barista.name }
  rescue WebAuthn::Error => e
    Rails.logger.warn("[checador] alta falló: #{e.class}: #{e.message}")
    render json: { error: "No se pudo registrar el Face ID. Intenta otra vez." }, status: :unprocessable_entity
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    render json: { error: "Este Face ID ya estaba dado de alta." }, status: :unprocessable_entity
  end

  private

  def expired_msg = "El QR ya cambió. Vuelve a escanear el del iPad."

  def already_enrolled_msg(barista)
    "#{barista.name} ya tiene Face ID dado de alta. Si cambió de celular, un admin debe quitar el anterior primero."
  end

  def device_label
    ua = request.user_agent.to_s
    if ua.include?("iPhone") then "iPhone"
    elsif ua.include?("iPad") then "iPad"
    elsif ua.include?("Android") then "Android"
    else "Celular"
    end
  end
end
