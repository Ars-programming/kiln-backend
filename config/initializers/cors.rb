# Strict CORS: only origins listed in CORS_ALLOWED_ORIGINS (comma separated) may call /api/*.
default_origins = Rails.env.production? ? "" : "http://localhost:3000"
allowed_origins = ENV.fetch("CORS_ALLOWED_ORIGINS", default_origins)
                     .split(",").map(&:strip).reject(&:empty?)

if Rails.env.production? && allowed_origins.empty?
  raise "CORS_ALLOWED_ORIGINS must be set in production"
end

Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    origins(*allowed_origins)
    resource "/api/*",
      headers: %w[Content-Type Accept Authorization],
      methods: %i[get post patch delete options],
      expose: %w[Retry-After],
      max_age: 600
  end
end
