require_relative "boot"
require_relative "kiln_mail"
require_relative "kiln_hosts"
require_relative "kiln_origins"
require_relative "kiln_proxies"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
# require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module KilnBackend
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true

    # Time zone used for "today" in admin statistics. Timestamps are stored in UTC.
    config.time_zone = ENV.fetch("APP_TIME_ZONE", "UTC")

    # Counter store for Rails 8 `rate_limit` (see app/controllers/concerns/rate_limited.rb).
    # Development and test use a null cache store, so rate limits get their own
    # in-process store there. Production overrides this to use Rails.cache.
    config.x.rate_limit_store = ActiveSupport::Cache::MemoryStore.new(size: 16.megabytes)

    # Notification emails go through NotificationDeliveryJob, which retries temporary
    # SMTP/network errors and, when this fallback is on, saves undeliverable messages
    # as .eml files in tmp/mails/undelivered instead of failing. On by default only in
    # development; override with MAIL_FILE_FALLBACK=true/false.
    config.action_mailer.delivery_job = "NotificationDeliveryJob"
    config.x.mail_file_fallback = KilnMail.flag(ENV["MAIL_FILE_FALLBACK"], default: Rails.env.development?)
  end
end
