class User < ApplicationRecord
  ROLES = %w[admin gerente barista].freeze

  # Secciones del backoffice que se le pueden prender o apagar a un gerente.
  # Usuarios no está: solo un admin puede crear usuarios o cambiar permisos.
  SECTIONS = {
    "Catálogo" => {
      "stock"      => "Productos",
      "insumos"    => "Stock",
      "produccion" => "Preparación"
    },
    "Operación" => {
      "ventas"      => "Ventas",
      "caja"        => "Caja",
      "efectivo"    => "Efectivo",
      "proveedores" => "Proveedores",
      "entradas"    => "Entradas",
      "merma"       => "Merma",
      "pruebas"     => "Pruebas",
      "procesos"    => "Procesos",
      "asistencia"  => "Asistencia"
    },
    "Números" => {
      "metricas"    => "Métricas",
      "tiempos"     => "Tiempos",
      "movimientos" => "Ingresos y egresos",
      "reportes"    => "Reportes",
      "facturacion" => "Facturación",
      "ganancias"   => "Ganancias",
      "analisis"    => "Análisis",
      "agente"      => "Agente"
    },
    "Sistema" => {
      "ajustes"    => "Ajustes",
      "api_tokens" => "API"
    }
  }.freeze
  SECTION_KEYS = SECTIONS.values.flat_map(&:keys).freeze

  has_secure_password

  normalizes :name, with: ->(name) { name.strip.downcase }
  normalizes :sections, with: ->(list) { Array(list).map(&:to_s) & SECTION_KEYS }

  has_many :orders, dependent: :nullify
  has_many :agent_messages, dependent: :destroy
  has_many :cash_counts, dependent: :destroy
  has_many :stock_count_attempts, dependent: :destroy
  has_many :money_count_attempts, dependent: :destroy
  has_many :cash_withdrawals, dependent: :destroy
  has_many :cash_deposits, dependent: :destroy
  has_many :supplier_payments, dependent: :restrict_with_error
  has_many :supplier_refunds, dependent: :restrict_with_error
  has_many :arrival_tickets, dependent: :restrict_with_error

  validates :name, presence: true, uniqueness: { case_sensitive: false }
  validates :role, inclusion: { in: ROLES }

  scope :admins,   -> { where(role: "admin") }
  scope :baristas, -> { where(role: "barista") }

  def admin?
    role == "admin"
  end

  def gerente?
    role == "gerente"
  end

  def barista?
    role == "barista"
  end

  # ¿Puede entrar a esta sección del backoffice?
  def can_see?(section)
    admin? || (gerente? && Array(sections).include?(section.to_s))
  end

  # Admin o gerente: entra al backoffice (el gerente ve solo lo permitido).
  def backoffice?
    admin? || gerente?
  end
end
