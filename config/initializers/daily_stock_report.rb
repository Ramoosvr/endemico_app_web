# Starts the morning stock report scheduler (DailyStockReport) in the
# production web server only (not in consoles, rake tasks or the release step).
Rails.application.config.after_initialize do
  if Rails.env.production? && defined?(Rails::Server)
    DailyStockReport.start_scheduler!
  end
end
