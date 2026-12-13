ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "support/mail_test_helpers"
require_relative "support/turnstile_test_helpers"

# Safety net: tests must never reach Cloudflare. Tests that need Turnstile install
# a fake transport with TurnstileTestHelpers#with_turnstile.
TurnstileVerifier.transport = ->(_form) { raise "Real Cloudflare Siteverify call attempted in tests" }

module ActiveSupport
  class TestCase
    # Run serially: rate-limit counters live in one shared in-process store and
    # every integration request comes from 127.0.0.1, so parallel workers
    # would interfere with each other's limits.
    parallelize(workers: 1)

    # Every test starts with an empty shared store, so rate-limit counters and spent
    # Turnstile tokens from one test can never leak into another (order-independent).
    setup { RateLimited.store.clear }

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    ADMIN_PASSWORD = "test-only-password-123".freeze
    ACTIVE_TOKEN = "active-test-token".freeze
    EXPIRED_TOKEN = "expired-test-token".freeze

    # Settings every production boot in a child process needs besides its own, so the
    # result never depends on the developer's .env (inherited from this process).
    PRODUCTION_BOOT_ENV = {
      "ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test", "SMTP_ADDRESS" => "smtp.kiln.test",
      "SMTP_USERNAME" => nil, "SMTP_PASSWORD" => nil, "TRUSTED_PROXIES" => nil, "TRUST_CLOUDFLARE_PROXIES" => nil
    }.freeze

    # Temporarily set environment variables for the duration of a block.
    def with_env(vars)
      original = vars.keys.to_h { |k| [ k, ENV[k] ] }
      vars.each { |k, v| ENV[k] = v }
      yield
    ensure
      original.each { |k, v| ENV[k] = v }
    end
  end
end

module ActionDispatch
  class IntegrationTest
    include ActionMailer::TestHelper
    include MailTestHelpers

    def json
      JSON.parse(response.body)
    end

    def auth_headers(token = ACTIVE_TOKEN)
      { "Authorization" => "Bearer #{token}" }
    end
  end
end
