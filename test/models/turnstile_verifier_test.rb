require "test_helper"

class TurnstileVerifierTest < ActiveSupport::TestCase
  include TurnstileTestHelpers

  def verifier(responder = nil, hostnames: [ "kiln.test" ], secret: TEST_SECRET, allow_missing_action: false)
    @calls = []
    transport = lambda do |form|
      @calls << form
      responder ? responder.call(form) : [ 200, OK_RESPONSE.merge("hostname" => "kiln.test").to_json ]
    end
    TurnstileVerifier.new(secret_key: secret, expected_hostnames: hostnames, allow_missing_action: allow_missing_action,
                          store: ActiveSupport::Cache::MemoryStore.new, transport: transport)
  end

  def answer(body, status: 200)
    ->(_form) { [ status, body.to_json ] }
  end

  test "a valid token passes and Siteverify gets secret, token, IP and an idempotency key" do
    result = verifier.verify(" #{VALID_TOKEN} ", remote_ip: "203.0.113.9")
    assert result.ok?
    form = @calls.sole
    assert_equal TEST_SECRET, form[:secret]
    assert_equal VALID_TOKEN, form[:response]
    assert_equal "203.0.113.9", form[:remoteip]
    assert_match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/, form[:idempotency_key])
  end

  test "missing, blank, non-string and oversized tokens are rejected without calling Cloudflare" do
    v = verifier
    [ nil, "", "   ", 123, "x" * 2049 ].each do |token|
      result = v.verify(token)
      assert_equal :invalid, result.status, token.inspect.first(20)
    end
    assert_empty @calls
  end

  test "Cloudflare's token errors are rejections (invalid, expired or already used)" do
    %w[invalid-input-response timeout-or-duplicate missing-input-response bad-request].each do |code|
      result = verifier(answer({ "success" => false, "error-codes" => [ code ] })).verify(VALID_TOKEN)
      assert_equal :invalid, result.status, code
      assert_equal code, result.reason
    end
  end

  test "a token is accepted only once, even if Cloudflare would accept it again" do
    v = verifier
    assert v.verify(VALID_TOKEN).ok?
    result = v.verify(VALID_TOKEN)
    assert_equal :invalid, result.status
    assert_equal "token-reused", result.reason
    assert_equal 1, @calls.size
  end

  test "wrong hostname is rejected" do
    result = verifier(answer(OK_RESPONSE.merge("hostname" => "evil.example"))).verify(VALID_TOKEN)
    assert_equal :invalid, result.status
    assert_equal "hostname-mismatch", result.reason
  end

  test "the action must be exactly contact: wrong, empty, differently cased or missing is rejected" do
    [ "login", "", "Contact", "contact ", nil ].each do |action|
      result = verifier(answer(OK_RESPONSE.merge("hostname" => "kiln.test", "action" => action))).verify(VALID_TOKEN)
      assert_equal [ :invalid, "action-mismatch" ], [ result.status, result.reason ], action.inspect
    end

    missing = { "success" => true, "hostname" => "kiln.test", "error-codes" => [] }
    result = verifier(answer(missing)).verify(VALID_TOKEN)
    assert_equal [ :invalid, "action-mismatch" ], [ result.status, result.reason ]
  end

  test "a missing action is accepted only when explicitly allowed (Cloudflare test secret outside production)" do
    missing = { "success" => true, "hostname" => "kiln.test", "error-codes" => [] }
    assert verifier(answer(missing), allow_missing_action: true).verify(VALID_TOKEN).ok?

    wrong = verifier(answer(missing.merge("action" => "login")), allow_missing_action: true).verify(VALID_TOKEN)
    assert_equal "action-mismatch", wrong.reason, "allowing a missing action must never allow a wrong one"
  end

  test "from_config is strict unless the configuration explicitly allows a missing action" do
    config = ActiveSupport::OrderedOptions.new
    config.secret_key = TEST_SECRET
    config.expected_hostnames = [ "kiln.test" ]
    missing = { "success" => true, "hostname" => "kiln.test", "error-codes" => [] }

    saved = TurnstileVerifier.instance_variable_get(:@transport)
    TurnstileVerifier.transport = answer(missing)
    assert_equal "action-mismatch", TurnstileVerifier.from_config(config).verify(VALID_TOKEN).reason
    config.allow_missing_action = "true" # only the boolean true counts
    assert_equal "action-mismatch", TurnstileVerifier.from_config(config).verify("#{VALID_TOKEN}-2").reason
    config.allow_missing_action = true
    assert TurnstileVerifier.from_config(config).verify("#{VALID_TOKEN}-3").ok?
  ensure
    TurnstileVerifier.transport = saved
  end

  test "timeouts and network errors fail closed as unavailable" do
    [ Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, SocketError, OpenSSL::SSL::SSLError, EOFError ].each do |error|
      result = verifier(->(_form) { raise error }).verify(VALID_TOKEN)
      assert_equal :unavailable, result.status, error.name
      assert result.unavailable?
    end
  end

  test "Cloudflare server errors, bad secrets and unreadable answers fail closed as unavailable" do
    [ answer({}, status: 500), answer({}, status: 429),
      answer({ "success" => false, "error-codes" => [ "internal-error" ] }),
      answer({ "success" => false, "error-codes" => [ "invalid-input-secret" ] }),
      answer({ "success" => false, "error-codes" => [] }),
      ->(_form) { [ 200, "<html>not json</html>" ] },
      ->(_form) { [ 200, "[]" ] } ].each_with_index do |responder, i|
      assert_equal :unavailable, verifier(responder).verify("#{VALID_TOKEN}-#{i}").status, "case #{i}"
    end
  end

  test "without expected hostnames nothing can be verified" do
    result = verifier(hostnames: []).verify(VALID_TOKEN)
    assert_equal :unavailable, result.status
    assert_empty @calls
  end

  test "enabled only when a secret key is configured" do
    assert verifier.enabled?
    assert_not verifier(secret: nil).enabled?
    assert_not verifier(secret: "  ").enabled?
  end

  test "logs reasons only, never the token or the secret" do
    io = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    verifier(answer({ "success" => false, "error-codes" => [ "timeout-or-duplicate" ] })).verify(VALID_TOKEN)
    verifier(->(_form) { raise Net::ReadTimeout }).verify(VALID_TOKEN)
    assert_includes io.string, "timeout-or-duplicate"
    assert_includes io.string, "Net::ReadTimeout"
    assert_not_includes io.string, VALID_TOKEN
    assert_not_includes io.string, TEST_SECRET
  ensure
    Rails.logger = original
  end
end
