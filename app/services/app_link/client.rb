require "net/http"

module AppLink
  # Habla con las funciones del servidor de la app (Supabase). La llave
  # POS_LOYALTY_SECRET vive en los secretos de Fly (y en .env en local); sin
  # ella todo lo de la app queda apagado y el POS sigue igual que siempre.
  class Client
    class Error < StandardError; end

    DEFAULT_URL = "https://upamfjiggghvyzhtcpzh.supabase.co/functions/v1".freeze
    TIMEOUT = 5

    def self.configured?
      secret.to_s.length >= 32
    end

    def self.secret
      ENV["POS_LOYALTY_SECRET"].presence
    end

    def self.base_url
      ENV["APP_FUNCTIONS_URL"].presence || DEFAULT_URL
    end

    # Pedidos de la app ("pos-orders") y sellos ("pos-loyalty").
    def self.orders(action, **params)  = post("pos-orders", action, params)
    def self.loyalty(action, **params) = post("pos-loyalty", action, params)

    def self.post(function, action, params)
      raise Error, "La app no está conectada (falta POS_LOYALTY_SECRET)." unless configured?

      uri = URI("#{base_url}/#{function}")
      request = Net::HTTP::Post.new(uri)
      request["Content-Type"] = "application/json"
      request["x-pos-secret"] = secret
      # POS de prueba (APP_TEST_POS=1): mientras la app no se lance, solo él recibe pedidos de la app.
      request["x-pos-test"] = "1" if ENV["APP_TEST_POS"] == "1"
      request.body = JSON.generate(params.merge(action: action))

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                 open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
        http.request(request)
      end
      body = JSON.parse(response.body.presence || "{}") rescue {}
      unless response.is_a?(Net::HTTPSuccess)
        raise Error, "La app respondió #{response.code}: #{body['error'] || 'sin detalle'}"
      end
      body
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse => e
      raise Error, "Sin conexión con la app (#{e.class.name.demodulize})."
    end
  end
end
