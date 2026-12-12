# El "relying party" de WebAuthn se arma con el dominio de cada petición, así funciona
# igual en live (https) y en local (localhost). Las passkeys quedan ligadas a ese dominio.
module WebauthnRelyingParty
  extend ActiveSupport::Concern

  private

  def relying_party
    @relying_party ||= WebAuthn::RelyingParty.new(
      allowed_origins: [ request.base_url ], id: request.host, name: "Endémico"
    )
  end
end
