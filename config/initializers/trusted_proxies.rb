# Client IP headers (Forwarded, X-Forwarded-For, Client-IP) are only honoured from trusted proxies:
# Rails' defaults (loopback, private networks) plus TRUSTED_PROXIES and, with
# TRUST_CLOUDFLARE_PROXIES=true, Cloudflare (config/kiln_proxies.rb). From anyone else they
# are removed, so request.remote_ip (rate limits, stored IPs) cannot be forged by a client
# that reaches the server directly.
Rails.application.config.middleware.insert_before(
  ActionDispatch::RemoteIp, KilnProxies::DropUntrustedForwarding,
  Rails.application.config.action_dispatch.trusted_proxies || ActionDispatch::RemoteIp::TRUSTED_PROXIES
)
