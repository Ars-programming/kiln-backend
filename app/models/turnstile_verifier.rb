require "net/http"

# Server-side check of a Cloudflare Turnstile token with the official Siteverify API:
# https://developers.cloudflare.com/turnstile/get-started/server-side-validation/
#
# Fails closed: a missing, malformed, expired, reused or foreign token is rejected, and
# when Cloudflare cannot be reached (timeout, network error, 5xx, unreadable answer)
# the result is :unavailable, which the caller must also treat as a rejection.
# The secret key and Cloudflare's answer are never shown to visitors or logged.
class TurnstileVerifier
  ENDPOINT = URI("https://challenges.cloudflare.com/turnstile/v0/siteverify").freeze
  ACTION = "contact" # must match the action set by the website widget
  MAX_TOKEN_LENGTH = 2048
  TOKEN_LIFETIME = 5.minutes # Cloudflare tokens are valid for 300 seconds
  TIMEOUT_SECONDS = 5

  # Error codes that mean the visitor's token is bad (retry the challenge).
  # Anything else (bad secret, internal-error, unknown) means we could not verify.
  TOKEN_ERROR_CODES = %w[missing-input-response invalid-input-response timeout-or-duplicate bad-request].freeze

  NETWORK_ERRORS = [ Timeout::Error, SocketError, SystemCallError, IOError, EOFError,
                     OpenSSL::SSL::SSLError, Net::HTTPBadResponse, Net::ProtocolError ].freeze

  Result = Struct.new(:status, :reason) do
    def ok? = status == :ok
    def unavailable? = status == :unavailable
  end

  class << self
    # Swappable in tests so no real request ever leaves the test suite.
    attr_writer :transport

    def transport
      @transport || method(:post_form)
    end

    def from_config(config = Rails.configuration.x.turnstile)
      new(secret_key: config.secret_key, expected_hostnames: config.expected_hostnames,
          allow_missing_action: config.allow_missing_action == true)
    end

    # POSTs the form to Siteverify; returns [http_status, body].
    def post_form(form)
      http = Net::HTTP.new(ENDPOINT.host, ENDPOINT.port)
      http.use_ssl = true
      http.open_timeout = http.read_timeout = http.write_timeout = TIMEOUT_SECONDS
      request = Net::HTTP::Post.new(ENDPOINT)
      request.set_form_data(form)
      response = http.request(request)
      [ response.code.to_i, response.body.to_s ]
    end
  end

  # allow_missing_action: accept a successful answer without an "action" field. Only
  # Cloudflare's dummy test secret answers like that; the initializer enables this solely
  # outside production with an explicitly configured test secret. Strict by default.
  def initialize(secret_key:, expected_hostnames:, allow_missing_action: false, store: RateLimited.store,
                 transport: self.class.transport)
    @secret_key = secret_key.to_s.strip.presence
    @allow_missing_action = allow_missing_action
    @expected_hostnames = Array(expected_hostnames).map { |h| h.to_s.strip.downcase }.reject(&:empty?)
    @store = store
    @transport = transport
  end

  # Turnstile is required whenever a secret key is configured (always in production).
  def enabled?
    !@secret_key.nil?
  end

  def verify(token, remote_ip: nil)
    token = token.is_a?(String) ? token.strip : ""
    return reject("missing-token") if token.empty?
    return reject("token-too-long") if token.length > MAX_TOKEN_LENGTH
    return unavailable("no-expected-hostnames") if @expected_hostnames.empty?
    # Each token is accepted at most once, even before Cloudflare's own duplicate check.
    return reject("token-reused") unless claim_token(token)

    status, body = @transport.call(
      { secret: @secret_key, response: token, remoteip: remote_ip.presence, idempotency_key: SecureRandom.uuid }.compact
    )
    return unavailable("http-#{status}") unless status == 200

    evaluate(JSON.parse(body))
  rescue JSON::ParserError, *NETWORK_ERRORS => e
    unavailable(e.class.name)
  end

  private
    def evaluate(data)
      return unavailable("unexpected-response") unless data.is_a?(Hash)

      unless data["success"] == true
        codes = Array(data["error-codes"]).map(&:to_s)
        return reject(codes.join(",")) if codes.any? && (codes - TOKEN_ERROR_CODES).empty?

        return unavailable(codes.join(",").presence || "unsuccessful")
      end

      return reject("hostname-mismatch") unless @expected_hostnames.include?(data["hostname"].to_s.downcase)
      return reject("action-mismatch") unless action_matches?(data)

      Result.new(:ok, nil)
    end

    # The action must be exactly "contact". A missing action is accepted only for Cloudflare's
    # dummy test secret (which never reports one), and only when explicitly allowed.
    def action_matches?(data)
      return data["action"] == ACTION if data.key?("action")

      @allow_missing_action
    end

    def claim_token(token)
      key = "turnstile-token:#{Digest::SHA256.hexdigest(token)}"
      @store.increment(key, 1, expires_in: TOKEN_LIFETIME).to_i == 1
    end

    def reject(reason)
      Rails.logger.info("[Turnstile] token rejected (#{reason})")
      Result.new(:invalid, reason)
    end

    def unavailable(reason)
      Rails.logger.error("[Turnstile] verification unavailable (#{reason})")
      Result.new(:unavailable, reason)
    end
end
