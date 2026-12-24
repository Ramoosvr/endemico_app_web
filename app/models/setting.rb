class Setting < ApplicationRecord
  validates :key, presence: true, uniqueness: true

  DEFAULTS = {
    "coverage_days"            => "7",
    "purchase_day"             => "wednesday",
    "alert_threshold_percent"  => "25",
    "supplier_name"            => "",
    "supplier_whatsapp"        => "",
    "ai_enabled"               => "false",
    "ai_api_key"               => "",
    "ai_model"                 => "claude-sonnet-4-6",
    "ai_system_prompt"         => "Eres el agente de analisis de Endemico, una cafeteria. Ayuda al dueno a decidir compras, detectar tendencias de consumo y optimizar stock. Responde en espanol, breve y directo. Usa los tools disponibles para consultar datos reales antes de contestar.",
    "clip_api_token"           => "",
    "clip_secret_key"          => "",
    "clip_serial_number"       => "",
    "clip_base_url"            => "https://api.payclip.io",
    "clip_enabled"             => "false",
    "usd_rate"                 => "18.00",
    "refund_pin"               => "",
    "slack_webhook_url"        => "",
    "matriz_inventario"        => "false",
    "slack_bot_token"          => "",
    "slack_signing_secret"     => "",
    "app_orders_open"          => "true",
    "daily_report_enabled"     => "true",
    "daily_report_hour"        => "6",
    "afternoon_report_enabled" => "true",
    "afternoon_report_hour"    => "13",
    "metribot_webhook_url"     => "",
    "chef_webhook_url"         => "",
    "checador_webhook_url"     => "",
    "procesos_webhook_url"     => "",
    "vision_morning_report"    => "06:30",
    "vision_afternoon_report"  => "13:30",
    "roz_mentions"             => "<@U0CNW4WELMU> <@U0CH147GKAP>",
    "roz_reminder_hours"       => "2",
    "roz_signing_secret"       => "",
    "roz_bot_token"            => "",
    "roz_channel"              => "C0CS6AW5ZFE",
    "roz_list_hour"            => "8",
    "edna_summary_hour"        => "21",
    "roz_owner_mention"        => "<@U0CH22KDSJH>",
    "corte_approver_mention"   => "<@U0CPY7M7C3W>",
    "corte_notice_mentions"    => "<@U0CH22KDSJH> <@U0CCS3S9BC1>", # Diego y Emma García
    "corte_tolerancia"         => "5",
    "corte_missing_enabled"    => "true",
    "corte_approver_name"      => "Bedelia",
    "corte_approver_users"     => "bedelia, bede",
    "roz_urgent_minutes"       => "60",
    "roz_urgent_owner_hour"    => "15",
    "paco_webhook_url"         => "",
    "buro_webhook_url"         => "",
    "buro_enabled"             => "true",
    "buro_hour"                => "9",
    "supplier_terms"           => '{"calido":{"name":"Calido","type":"consigna","day":5},"jazmin galvez":{"name":"Jazmin Galvez","type":"adelantado"}}',
    "minigeorge_webhook_url"   => "",
    "minigeorge_enabled"       => "true",
    "minigeorge_morning_hour"  => "6",
    "minigeorge_afternoon_hour" => "13",
    "shift_cutoff_hour"        => "12",
    "shift_morning_start"      => "06:00",
    "shift_morning_end"        => "14:00",
    "shift_afternoon_start"    => "13:00",
    "shift_afternoon_end"      => "21:00",
    "shift_sunday_start"       => "10:00",
    "shift_sunday_end"         => "18:00",
    "vision_sunday_report"     => "10:30",
    "vision_abrir_check"       => "true",
    "vision_abrir_minutes"     => "60",
    "late_tolerance_minutes"   => "10",
    "sales_report_enabled"     => "true",
    "sales_report_fallback_hour" => "23",
    "sales_report_google_user_id" => "",
    "reportes_webhook_url"     => "",
    "public_base_url"          => "https://endemico-pos.fly.dev"
  }.freeze

  TYPED_KEYS = {
    "coverage_days"           => :integer,
    "alert_threshold_percent" => :integer,
    "ai_enabled"              => :boolean,
    "clip_enabled"            => :boolean,
    "matriz_inventario"       => :boolean,
    "app_orders_open"         => :boolean,
    "daily_report_enabled"    => :boolean,
    "daily_report_hour"       => :integer,
    "afternoon_report_enabled" => :boolean,
    "afternoon_report_hour"   => :integer,
    "roz_reminder_hours"      => :integer,
    "roz_urgent_minutes"      => :integer,
    "roz_urgent_owner_hour"   => :integer,
    "usd_rate"                => :decimal,
    "corte_tolerancia"        => :decimal,
    "corte_missing_enabled"   => :boolean,
    "shift_cutoff_hour"       => :integer,
    "late_tolerance_minutes"  => :integer,
    "vision_abrir_check"      => :boolean,
    "vision_abrir_minutes"    => :integer,
    "sales_report_enabled"    => :boolean,
    "buro_enabled"            => :boolean,
    "buro_hour"               => :integer,
    "minigeorge_enabled"      => :boolean,
    "minigeorge_morning_hour" => :integer,
    "minigeorge_afternoon_hour" => :integer,
    "sales_report_fallback_hour" => :integer
  }.freeze

  def self.get(key)
    raw = find_by(key: key.to_s)&.value
    raw = DEFAULTS[key.to_s] if raw.nil?
    cast(key.to_s, raw)
  end

  def self.set(key, value)
    record = find_or_initialize_by(key: key.to_s)
    record.value = value.to_s
    record.save!
    record
  end

  def self.all_with_defaults
    stored = all.index_by(&:key)
    DEFAULTS.map { |k, default| [ k, stored[k]&.value || default ] }.to_h
  end

  def self.cast(key, raw)
    return nil if raw.nil?
    case TYPED_KEYS[key]
    when :integer then raw.to_i
    when :decimal then BigDecimal(raw.to_s)
    when :boolean then ActiveModel::Type::Boolean.new.cast(raw)
    else raw
    end
  end
end
