# Fake Cloudflare Siteverify for tests: no real request ever leaves the test suite.
module TurnstileTestHelpers
  TEST_SECRET = "test-secret-for-mocked-siteverify".freeze
  VALID_TOKEN = "valid-token-from-widget".freeze
  OK_RESPONSE = { "success" => true, "challenge_ts" => "2026-12-08T10:00:00.000Z",
                  "hostname" => "localhost", "error-codes" => [], "action" => "contact" }.freeze

  # Turns the check on with a fake transport. The responder receives each form Rails
  # would POST to Cloudflare and returns [http_status, body] or raises (network failures).
  def with_turnstile(responder = nil, hostnames: [ "localhost" ])
    config = Rails.configuration.x.turnstile
    saved = [ config.secret_key, config.expected_hostnames, config.allow_missing_action,
              TurnstileVerifier.instance_variable_get(:@transport) ]
    @siteverify_calls = []
    config.secret_key = TEST_SECRET
    config.expected_hostnames = hostnames
    config.allow_missing_action = false # strict, as in production
    TurnstileVerifier.transport = lambda do |form|
      @siteverify_calls << form
      responder ? responder.call(form) : [ 200, OK_RESPONSE.to_json ]
    end
    yield
  ensure
    config.secret_key, config.expected_hostnames, config.allow_missing_action = saved[0], saved[1], saved[2]
    TurnstileVerifier.transport = saved[3]
  end

  def siteverify_answer(body, status: 200)
    ->(_form) { [ status, body.to_json ] }
  end
end
