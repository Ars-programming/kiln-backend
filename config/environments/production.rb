require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Skip http-to-https redirect for the health check endpoint, so load balancers and
  # container platforms can probe it over plain HTTP.
  config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Proxies whose X-Forwarded-For Rails may trust, in addition to Rails' defaults
  # (loopback and private networks): TRUSTED_PROXIES (IPs / CIDR ranges) and, with
  # TRUST_CLOUDFLARE_PROXIES=true, Cloudflare's edge ranges. See config/kiln_proxies.rb.
  # Without this, behind Cloudflare every visitor would appear as a Cloudflare address
  # (shared rate limits). Leave both empty if Rails sits directly on the internet.
  extra_proxies = KilnProxies.extra
  if extra_proxies.any?
    config.action_dispatch.trusted_proxies = ActionDispatch::RemoteIp::TRUSTED_PROXIES + extra_proxies
  end

  # Share rate-limit counters across all Puma processes via Solid Cache (Rails.cache).
  config.x.rate_limit_store = nil

  # Replace the default in-process and non-durable queuing backend for Active Job.
  # Its tables live in the main database. Jobs run in a separate `bin/jobs` process, or
  # inside the web server with SOLID_QUEUE_IN_PUMA=true (one service, e.g. a free host).
  config.active_job.queue_adapter = :solid_queue

  # Email via SMTP, configured only through environment variables (see .env.example).
  # Delivery errors raise inside NotificationDeliveryJob: temporary ones are retried,
  # and failures stay visible in Solid Queue. They never affect the API response.
  config.action_mailer.delivery_method = :smtp
  config.action_mailer.raise_delivery_errors = true
  config.action_mailer.default_url_options = { host: KilnHosts.primary, protocol: "https" }
  config.action_mailer.smtp_settings = KilnMail.smtp_settings
  mail_errors = KilnMail.production_errors
  raise "Email is not configured for production: #{mail_errors.join('; ')}" if mail_errors.any?
  if KilnMail.delivery_disabled?
    config.action_mailer.perform_deliveries = false
    config.after_initialize { Rails.logger.warn("[Mail] MAIL_DELIVERY_DISABLED is set: no notification emails are sent") }
  end

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # DNS rebinding / Host header protection: only the public API host names in APP_HOST
  # (comma-separated; ".example.com" also allows subdomains) are accepted. Requests
  # for any other Host get 403. The app refuses to boot without APP_HOST.
  app_hosts = KilnHosts.list
  raise "APP_HOST must be set in production (public host name of the API)" if app_hosts.empty?

  config.hosts = app_hosts
  # The health check stays reachable by IP or internal host name.
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
