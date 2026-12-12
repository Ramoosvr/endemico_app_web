module Attendance
  # Tokens firmados para los QR del checador.
  # - checada: lo muestra el iPad, cambia cada 30 s y vale 90 s (prueba que estás en la cafetería).
  # - alta: lo genera un admin para dar de alta el Face ID de una barista; vale 15 min.
  module QrToken
    PUNCH_TTL = 90.seconds
    ENROLL_TTL = 15.minutes

    def self.verifier = Rails.application.message_verifier("attendance-qr")

    def self.punch_token(at = Time.current)
      verifier.generate({ "k" => "punch", "t" => at.to_i }, expires_in: PUNCH_TTL, purpose: :punch)
    end

    def self.valid_punch?(token)
      verifier.verified(token.to_s, purpose: :punch).present?
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      false
    end

    def self.enroll_token(barista)
      verifier.generate({ "b" => barista.id }, expires_in: ENROLL_TTL, purpose: :enroll)
    end

    def self.barista_for_enroll(token)
      data = verifier.verified(token.to_s, purpose: :enroll)
      data && Barista.active.find_by(id: data["b"])
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      nil
    end

    def self.svg(url)
      RQRCode::QRCode.new(url).as_svg(module_size: 6, standalone: true, use_path: true, viewbox: true,
                                      color: "2B1A10", fill: "ffffff")
    end
  end
end
