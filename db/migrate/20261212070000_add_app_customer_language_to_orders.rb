class AddAppCustomerLanguageToOrders < ActiveRecord::Migration[8.1]
  def change
    # Idioma de la app del cliente ("es"/"en"): el barista escribe el motivo del cambio en ese idioma.
    add_column :orders, :app_customer_language, :string
  end
end
