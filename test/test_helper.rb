ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "support/mail_test_helpers"

module ActiveSupport
  class TestCase
    # Run serially: rate-limit counters live in one shared in-process store and
    # every integration request comes from 127.0.0.1, so parallel workers
    # would interfere with each other's limits.
    parallelize(workers: 1)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    ADMIN_PASSWORD = "test-only-password-123".freeze
    ACTIVE_TOKEN = "active-test-token".freeze
    EXPIRED_TOKEN = "expired-test-token".freeze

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

    setup { RateLimited.store.clear }

    def json
      JSON.parse(response.body)
    end

    def auth_headers(token = ACTIVE_TOKEN)
      { "Authorization" => "Bearer #{token}" }
    end
  end
end
