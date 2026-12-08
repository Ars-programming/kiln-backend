# Cloudflare Turnstile bot check for the contact form (see app/models/turnstile_verifier.rb).
#
# TURNSTILE_SECRET_KEY            Secret key of your Turnstile widget. Required in production.
#                                 In development/test, leaving it empty turns the check off.
# TURNSTILE_EXPECTED_HOSTNAMES    Optional, comma-separated. Hostnames a token may come from.
#                                 Defaults to the hosts in CORS_ALLOWED_ORIGINS (the website).
#
# Every token must be for the action "contact". Only outside production, and only when one of
# Cloudflare's test secrets is configured explicitly, may the answer lack an action (the test
# secret never reports one). Production refuses test secrets, so it is always strict.
# Cloudflare's documented dummy secret keys (always pass, always fail, "already spent"):
# https://developers.cloudflare.com/turnstile/troubleshooting/testing/
turnstile_test_secrets = %w[1x0000000000000000000000000000000AA 2x0000000000000000000000000000000AA
                            3x0000000000000000000000000000000AA].freeze

turnstile = Rails.application.config.x.turnstile
turnstile.secret_key = ENV["TURNSTILE_SECRET_KEY"].to_s.strip.presence

explicit_hosts = ENV["TURNSTILE_EXPECTED_HOSTNAMES"].to_s.split(",").map { |h| h.strip.downcase }.reject(&:empty?)
cors_hosts = ENV.fetch("CORS_ALLOWED_ORIGINS", Rails.env.production? ? "" : "http://localhost:3000")
  .split(",").filter_map do |origin|
    URI.parse(origin.strip).host&.downcase
  rescue URI::InvalidURIError
    nil
  end
turnstile.expected_hostnames = (explicit_hosts.presence || cors_hosts).uniq.freeze
turnstile.allow_missing_action = !Rails.env.production? && turnstile_test_secrets.include?(turnstile.secret_key)

if Rails.env.production?
  raise "TURNSTILE_SECRET_KEY must be set in production" if turnstile.secret_key.nil?

  if turnstile_test_secrets.include?(turnstile.secret_key)
    raise "TURNSTILE_SECRET_KEY is a Cloudflare test key; use your widget's real secret key in production"
  end
end
