require "ipaddr"

# Proxies whose X-Forwarded-For header Rails may trust (production), so request.remote_ip
# is the visitor's address and not a proxy's. Loaded from config/application.rb.
#
#   TRUSTED_PROXIES           Extra IPs / CIDR ranges, comma-separated (e.g. your load
#                             balancer). An invalid entry stops the app from booting.
#   TRUST_CLOUDFLARE_PROXIES  "true" when the API is behind Cloudflare's proxy (orange
#                             cloud): Cloudflare's published edge ranges are trusted too.
#
# Rails always trusts loopback and private networks as well. remote_ip is the first
# untrusted address from the right of X-Forwarded-For, so a forged left-hand entry is
# ignored. Rails itself reads X-Forwarded-For from any sender, though, so
# DropUntrustedForwarding removes it when the request does not come from a trusted
# proxy: a request that bypasses Cloudflare keeps its own address.
module KilnProxies
  class InvalidProxy < ArgumentError; end

  # Rack middleware, inserted before ActionDispatch::RemoteIp
  # (config/initializers/trusted_proxies.rb).
  class DropUntrustedForwarding
    HEADERS = %w[HTTP_FORWARDED HTTP_X_FORWARDED_FOR HTTP_CLIENT_IP].freeze # Rack reads Forwarded first

    def initialize(app, proxies)
      @app = app
      @proxies = proxies
    end

    def call(env)
      HEADERS.each { |header| env.delete(header) } unless trusted?(env["REMOTE_ADDR"])
      @app.call(env)
    end

    private
      def trusted?(address)
        ip = IPAddr.new(address.to_s)
        @proxies.any? { |proxy| proxy === ip }
      rescue IPAddr::Error
        false
      end
  end

  # Source: https://www.cloudflare.com/ips-v4 and https://www.cloudflare.com/ips-v6
  # (retrieved 2026-12-08). Cloudflare rarely changes these; re-check them when deploying.
  CLOUDFLARE_RANGES = %w[
    173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18
    108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17
    162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
    2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32
    2a06:98c0::/29 2c0f:f248::/32
  ].freeze

  module_function

  def cloudflare?(env = ENV)
    %w[true 1 yes on].include?(env["TRUST_CLOUDFLARE_PROXIES"].to_s.strip.downcase)
  end

  # Extra proxies to trust (IPAddr objects), on top of Rails' defaults.
  def extra(env = ENV)
    custom = env["TRUSTED_PROXIES"].to_s.split(",").map(&:strip).reject(&:empty?).map do |entry|
      IPAddr.new(entry)
    rescue IPAddr::Error
      raise InvalidProxy, "TRUSTED_PROXIES entry #{entry.inspect} is not an IP address or CIDR range"
    end
    custom += CLOUDFLARE_RANGES.map { |range| IPAddr.new(range) } if cloudflare?(env)
    custom.uniq
  end
end
