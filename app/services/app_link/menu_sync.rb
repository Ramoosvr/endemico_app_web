module AppLink
  # Manda a la app los precios del POS cuando cambian (Backoffice o Matriz),
  # para que la app cobre exactamente lo mismo que la caja.
  module MenuSync
    KEY = "app_menu_fingerprint".freeze

    module_function

    def fingerprint
      [ Product.maximum(:updated_at), OptionGroup.maximum(:updated_at), OptionChoice.maximum(:updated_at) ]
        .map { |t| t&.to_f }.join(":")
    end

    def run_if_changed
      current = fingerprint
      return nil if Setting.find_by(key: KEY)&.value == current
      run(current)
    end

    def run(current = fingerprint)
      payload = Menu.export(Product.pluck(:id))
      result = Client.orders("menu", products: payload[:products], choices: payload[:choices])
      Setting.set(KEY, current) if result["ok"]
      result
    rescue Client::Error => e
      Rails.logger.warn("[app] precios no enviados: #{e.message}")
      nil
    end
  end
end
