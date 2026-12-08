# Strict CORS: only the website origins in CORS_ALLOWED_ORIGINS (comma-separated, see
# config/kiln_origins.rb) may call /api/* from a browser. Invalid entries stop the boot.
#
# Development only: any http://localhost:<port> (or 127.0.0.1 / [::1]) is also allowed, so
# the website can run on another local port (e.g. a preview on :3002). Production and test
# never get this; production requires https origins.
production = Rails.env.production?
allowed_origins = KilnOrigins.parse(
  ENV.fetch("CORS_ALLOWED_ORIGINS", production ? "" : "http://localhost:3000"), production: production
)

if production && allowed_origins.empty?
  raise "CORS_ALLOWED_ORIGINS must be set in production"
end

cors_origins = allowed_origins.dup
cors_origins << KilnOrigins::LOCAL_DEV_ORIGIN if Rails.env.development?

Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    origins(*cors_origins)
    resource "/api/*",
      headers: %w[Content-Type Accept Authorization],
      methods: %i[get post patch delete options],
      expose: %w[Retry-After],
      max_age: 600
  end
end
