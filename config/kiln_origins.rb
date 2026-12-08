require "uri"

# Website origins allowed to call the API from a browser (CORS), read from
# CORS_ALLOWED_ORIGINS (comma-separated). Loaded from config/application.rb so the CORS
# and Turnstile initializers share one parser.
#
# Every entry must be a bare origin: scheme://host[:port], nothing else. Invalid entries
# stop the app from booting instead of being ignored. Production only accepts https.
module KilnOrigins
  # Development only: the website may run on any local port (e.g. a second preview on
  # :3002). Loopback hosts over plain http, nothing else.
  LOCAL_DEV_ORIGIN = %r{\Ahttp://(localhost|127\.0\.0\.1|\[::1\]):\d{1,5}\z}

  class InvalidOrigin < ArgumentError; end

  module_function

  def parse(value, production:)
    value.to_s.split(",").map(&:strip).reject(&:empty?).map { |entry| normalize(entry, production: production) }.uniq
  end

  # "https://Example.com:443/" -> "https://example.com"
  def normalize(entry, production:)
    uri = URI.parse(entry)
    unless uri.is_a?(URI::HTTP) && !uri.host.to_s.empty? && uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil? &&
           [ "", "/" ].include?(uri.path)
      raise InvalidOrigin, "CORS_ALLOWED_ORIGINS entry #{entry.inspect} is not an origin like https://www.example.com"
    end
    if production && uri.scheme != "https"
      raise InvalidOrigin, "CORS_ALLOWED_ORIGINS entry #{entry.inspect} must use https in production"
    end

    port = uri.port == uri.default_port ? "" : ":#{uri.port}"
    "#{uri.scheme}://#{uri.host.downcase}#{port}"
  rescue URI::InvalidURIError
    raise InvalidOrigin, "CORS_ALLOWED_ORIGINS entry #{entry.inspect} is not a valid URL"
  end

  # Host names of the given origins (used as the expected Turnstile hostnames).
  def hosts(origins)
    origins.map { |origin| URI.parse(origin).host }.uniq
  end
end
