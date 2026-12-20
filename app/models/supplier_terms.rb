# Forma de pago de cada proveedor (Ajustes → Buró de Crédito):
#   momento    → se paga cuando llega (lo normal).
#   adelantado → se paga antes; al llegar la mercancía ya está pagada.
#   consigna   → entrega y el pago se acumula hasta el día de corte (ej. viernes).
# Se guarda en el Setting "supplier_terms" como JSON:
#   { "calido" => { "name" => "Calido", "type" => "consigna", "day" => 5 } }
module SupplierTerms
  module_function

  KEY = "supplier_terms".freeze
  TYPES = {
    "momento" => "Al momento",
    "adelantado" => "Por adelantado",
    "consigna" => "A consigna"
  }.freeze
  DAYS = %w[domingo lunes martes miércoles jueves viernes sábado].freeze
  DEFAULT_DAY = 5 # viernes

  def all
    raw = JSON.parse(Setting.get(KEY).to_s.presence || "{}")
    raw.is_a?(Hash) ? raw : {}
  rescue JSON::ParserError
    {}
  end

  def for(supplier)
    t = all[SupplierPayment.normalize(supplier)] || {}
    type = TYPES.key?(t["type"]) ? t["type"] : "momento"
    { type: type, day: (t["day"] || DEFAULT_DAY).to_i.clamp(0, 6) }
  end

  def type(supplier) = self.for(supplier)[:type]
  def consigna?(supplier) = type(supplier) == "consigna"
  def adelantado?(supplier) = type(supplier) == "adelantado"
  def day(supplier) = self.for(supplier)[:day]
  def day_name(supplier) = DAYS[day(supplier)]

  # Proveedores a consigna cuyo corte es hoy.
  def consigna_due?(supplier, date = Date.current) = consigna?(supplier) && day(supplier) == date.wday

  # Para el iPad (Nuevo ticket): { "calido" => { type: "consigna", day: "viernes" } }
  def for_js
    all.to_h do |k, t|
      type = TYPES.key?(t["type"]) ? t["type"] : "momento"
      [ k, { type: type, day: DAYS[(t["day"] || DEFAULT_DAY).to_i.clamp(0, 6)] } ]
    end
  end

  # rows: [{ name:, type:, day: }] desde el formulario de Ajustes.
  # Solo se guardan los que no son "al momento" (lo normal).
  def save!(rows)
    data = {}
    Array(rows).each do |r|
      name = r[:name].to_s.squish
      type = r[:type].to_s
      next if name.blank? || !TYPES.key?(type) || type == "momento"
      entry = { "name" => name, "type" => type }
      entry["day"] = r[:day].to_i.clamp(0, 6) if type == "consigna"
      data[SupplierPayment.normalize(name)] = entry
    end
    Setting.set(KEY, data.to_json)
  end
end
