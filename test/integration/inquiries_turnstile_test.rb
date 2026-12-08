require "test_helper"

# Contact form with Cloudflare Turnstile switched on. Siteverify is always mocked.
class InquiriesTurnstileTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include TurnstileTestHelpers

  VALID = { name: "Jane Doe", email: "jane@example.com", service: "Website",
            message: "We would love a new website for our studio." }.freeze

  def submit(extra = {}, ip: "198.51.100.1", token: VALID_TOKEN)
    payload = VALID.merge(started_at: ((Time.current - 10.seconds).to_f * 1000).to_i)
    payload[:turnstile_token] = token unless token.nil?
    post "/api/v1/inquiries", params: payload.merge(extra).to_json,
         headers: { "Content-Type" => "application/json", "X-Forwarded-For" => ip }
  end

  def assert_rejected(code, status)
    assert_response status
    assert_equal code, json["error"]["code"]
    assert_not_includes response.body, TEST_SECRET
    assert_not_includes response.body, "error-codes"
  end

  test "a valid token: inquiry saved, admin notified, 201" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@example.com") do
      with_turnstile do
        assert_difference("Inquiry.count", 1) do
          assert_enqueued_emails(1) { submit }
        end
      end
    end
    assert_response :created
    assert_equal "received", json["data"]["status"]
    assert_equal VALID_TOKEN, @siteverify_calls.sole[:response]
    assert_equal "198.51.100.1", @siteverify_calls.sole[:remoteip]
  end

  test "the token is also accepted nested under inquiry" do
    with_turnstile do
      payload = { inquiry: VALID.merge(turnstile_token: VALID_TOKEN, started_at: ((Time.current - 10.seconds).to_f * 1000).to_i) }
      assert_difference("Inquiry.count", 1) do
        post "/api/v1/inquiries", params: payload.to_json, headers: { "Content-Type" => "application/json" }
      end
    end
    assert_response :created
  end

  test "missing token: 422 verification_failed, nothing saved, Cloudflare not called" do
    with_turnstile do
      assert_no_difference("Inquiry.count") { submit(token: nil) }
    end
    assert_rejected "verification_failed", :unprocessable_content
    assert_empty @siteverify_calls
  end

  test "invalid, expired and reused tokens are rejected (Cloudflare's answers)" do
    { "invalid-input-response" => "203.0.113.1", "timeout-or-duplicate" => "203.0.113.2" }.each do |code, ip|
      with_turnstile(siteverify_answer({ "success" => false, "error-codes" => [ code ] })) do
        assert_no_difference("Inquiry.count") { submit(ip: ip) }
      end
      assert_rejected "verification_failed", :unprocessable_content
    end
  end

  test "a token that already succeeded once cannot be used again" do
    with_turnstile do
      submit(ip: "203.0.113.10")
      assert_response :created
      assert_no_difference("Inquiry.count") { submit(ip: "203.0.113.11") }
      assert_rejected "verification_failed", :unprocessable_content
      assert_equal 1, @siteverify_calls.size
    end
  end

  test "a token issued for another hostname is rejected" do
    with_turnstile(siteverify_answer(OK_RESPONSE.merge("hostname" => "attacker.example"))) do
      assert_no_difference("Inquiry.count") { submit }
    end
    assert_rejected "verification_failed", :unprocessable_content
  end

  test "a token for another action, or with no action at all, is rejected" do
    [ OK_RESPONSE.merge("action" => "login"), OK_RESPONSE.except("action") ].each_with_index do |answer, i|
      with_turnstile(siteverify_answer(answer)) do
        assert_no_difference("Inquiry.count") { submit(token: "#{VALID_TOKEN}-#{i}") }
      end
      assert_rejected "verification_failed", :unprocessable_content
    end
    assert_enqueued_emails 0
  end

  test "Cloudflare timeout: 503, nothing saved, no email (fail closed)" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@example.com") do
      with_turnstile(->(_form) { raise Net::ReadTimeout }) do
        assert_no_difference("Inquiry.count") do
          assert_no_enqueued_emails { submit }
        end
      end
    end
    assert_rejected "verification_unavailable", :service_unavailable
  end

  test "Cloudflare failure (5xx or internal-error): 503, nothing saved" do
    [ siteverify_answer({}, status: 502), siteverify_answer({ "success" => false, "error-codes" => [ "internal-error" ] }) ]
      .each_with_index do |responder, i|
        with_turnstile(responder) do
          assert_no_difference("Inquiry.count") { submit(ip: "203.0.113.#{30 + i}", token: "token-#{i}") }
        end
        assert_rejected "verification_unavailable", :service_unavailable
      end
  end

  test "field errors come first and do not use up the token" do
    with_turnstile do
      submit({ email: "not-an-email" })
      assert_response :unprocessable_content
      assert_equal "validation_failed", json["error"]["code"]
      assert_empty @siteverify_calls

      submit
      assert_response :created
    end
  end

  test "existing protections still apply before Turnstile" do
    with_turnstile do
      # Honeypot: silent 201, not saved, Cloudflare not asked.
      assert_no_difference("Inquiry.count") { submit({ website: "http://spam.example" }, ip: "203.0.113.40") }
      assert_response :created
      # Missing started_at: silent 201, not saved.
      assert_no_difference("Inquiry.count") { submit({ started_at: nil }, ip: "203.0.113.41") }
      assert_response :created
      assert_empty @siteverify_calls
    end
  end

  test "rate limiting still applies with Turnstile on" do
    with_turnstile(siteverify_answer({ "success" => false, "error-codes" => [ "invalid-input-response" ] })) do
      5.times { |n| submit(ip: "203.0.113.50", token: "bad-#{n}") }
      submit(ip: "203.0.113.50", token: "bad-6")
      assert_response :too_many_requests
      assert_equal "rate_limited", json["error"]["code"]
      assert_equal 5, @siteverify_calls.size
    end
  end

  test "with no secret key configured (development) the form works without a token" do
    assert_nil Rails.configuration.x.turnstile.secret_key
    assert_difference("Inquiry.count", 1) { submit(token: nil) }
    assert_response :created
  end
end
