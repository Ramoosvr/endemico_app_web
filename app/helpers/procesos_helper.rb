module ProcesosHelper
  DIAS  = %w[domingo lunes martes miércoles jueves viernes sábado].freeze
  MESES = %w[enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre].freeze

  # "viernes 11 de diciembre"
  def fecha_larga(date)
    "#{DIAS[date.wday]} #{date.day} de #{MESES[date.month - 1]}"
  end

  # "vie 11 dic"
  def fecha_corta(date)
    "#{DIAS[date.wday][0, 3]} #{date.day} #{MESES[date.month - 1][0, 3]}"
  end
end
