require "test_helper"

class InquiriesApiTest < ActionDispatch::IntegrationTest
  VALID = { name: "Jane Doe", email: "jane@example.com", service: "Website",
            message: "We would love a new website for our studio." }.freeze

  # The website always sends started_at (when the form was shown); add a realistic one
  # unless the test sets it explicitly.
  def with_started_at(payload)
    return payload.merge(inquiry: with_started_at(payload[:inquiry])) if payload.key?(:inquiry)
    return payload if payload.key?(:started_at)

    payload.merge(started_at: ((Time.current - 10.seconds).to_f * 1000).to_i)
  end

  def submit(payload = VALID, headers: {})
    post "/api/v1/inquiries", params: with_started_at(payload).to_json,
         headers: { "Content-Type" => "application/json", "User-Agent" => "MinitestBrowser" }.merge(headers)
  end

  test "creates an inquiry and returns 201 with a minimal body" do
    assert_difference("Inquiry.count", 1) { submit }
    assert_response :created
    assert_equal "application/json", response.media_type
    assert_equal %w[data], json.keys
    assert_equal "received", json["data"]["status"]
    assert json["data"]["created_at"].present?
    assert_not json["data"].key?("id")

    inquiry = Inquiry.order(:id).last
    assert_equal "pending", inquiry.status
    assert_equal "jane@example.com", inquiry.email
    assert_equal "127.0.0.1", inquiry.ip_address
    assert_equal "MinitestBrowser", inquiry.user_agent
  end

  test "accepts payload nested under inquiry" do
    assert_difference("Inquiry.count", 1) { submit({ inquiry: VALID }) }
    assert_response :created
  end

  test "ignores fields that are not permitted" do
    submit(VALID.merge(status: "archived", ip_address: "1.2.3.4", read_at: Time.current))
    assert_response :created
    inquiry = Inquiry.order(:id).last
    assert_equal "pending", inquiry.status
    assert_equal "127.0.0.1", inquiry.ip_address
    assert_nil inquiry.read_at
  end

  test "returns 422 with field details for invalid data" do
    assert_no_difference("Inquiry.count") { submit({ name: "", email: "nope", message: "short", service: "Hacking" }) }
    assert_response :unprocessable_content
    error = json["error"]
    assert_equal "validation_failed", error["code"]
    assert error["message"].present?
    assert_equal %w[email message name service], error["details"].keys.sort
    assert_kind_of Array, error["details"]["email"]
  end

  test "a submission with only started_at (all fields empty) returns 422" do
    submit({})
    assert_response :unprocessable_content
    assert_equal "validation_failed", json["error"]["code"]
  end

  test "malformed JSON returns 400" do
    post "/api/v1/inquiries", params: "{not json", headers: { "Content-Type" => "application/json" }
    assert_response :bad_request
    assert_equal "bad_request", json["error"]["code"]
  end

  test "honeypot submissions get a success response but are not saved" do
    assert_no_difference("Inquiry.count") { submit(VALID.merge(website: "http://spam.example")) }
    assert_response :created
    assert_equal "received", json["data"]["status"]
  end

  test "submissions faster than three seconds are dropped" do
    now_ms = (Time.current.to_f * 1000).to_i
    assert_no_difference("Inquiry.count") { submit(VALID.merge(started_at: now_ms)) }
    assert_response :created

    old_ms = ((Time.current - 10.seconds).to_f * 1000).to_i
    assert_difference("Inquiry.count", 1) { submit(VALID.merge(started_at: old_ms)) }
    assert_response :created
  end

  test "submissions without a valid started_at are treated as spam" do
    [ nil, "", "yesterday", "12345", { "a" => 1 } ].each_with_index do |value, i|
      assert_no_difference("Inquiry.count", "started_at=#{value.inspect}") do
        submit(VALID.merge(started_at: value), headers: { "X-Forwarded-For" => "198.51.100.#{i + 1}" })
      end
      assert_response :created
      assert_equal "received", json["data"]["status"]
    end

    assert_no_emails do
      assert_no_difference("Inquiry.count") do
        post "/api/v1/inquiries", params: VALID.to_json, headers: { "Content-Type" => "application/json" }
      end
    end
    assert_response :created
  end

  test "a started_at far in the future is treated as spam" do
    [ 6.minutes, 1.day, 10.years ].each_with_index do |ahead, i|
      future_ms = ((Time.current + ahead).to_f * 1000).to_i
      assert_no_emails do
        assert_no_difference("Inquiry.count", "started_at #{ahead.inspect} ahead") do
          submit(VALID.merge(started_at: future_ms), headers: { "X-Forwarded-For" => "198.51.100.#{50 + i}" })
        end
      end
      assert_response :created
      assert_equal "received", json["data"]["status"]
    end
  end

  test "a visitor whose clock runs a few minutes fast is still accepted" do
    slightly_ahead = ((Time.current + 2.minutes).to_f * 1000).to_i
    assert_difference("Inquiry.count", 1) { submit(VALID.merge(started_at: slightly_ahead)) }
    assert_response :created
  end

  test "an old started_at (form left open for hours) is still accepted" do
    two_days_ago = ((Time.current - 2.days).to_f * 1000).to_i
    assert_difference("Inquiry.count", 1) { submit(VALID.merge(started_at: two_days_ago)) }
    assert_response :created
  end

  test "oversized bodies are rejected with 413" do
    assert_no_difference("Inquiry.count") { submit(VALID.merge(message: "x" * 70_000)) }
    assert_response :content_too_large
    assert_equal "payload_too_large", json["error"]["code"]
  end

  test "rate limits to 5 submissions per 10 minutes per IP" do
    5.times do
      submit
      assert_response :created
    end
    assert_no_difference("Inquiry.count") { submit }
    assert_response :too_many_requests
    assert_equal "rate_limited", json["error"]["code"]
    assert_equal "600", response.headers["Retry-After"]
  end

  test "a valid inquiry enqueues exactly one admin email" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      assert_enqueued_emails(1) { submit }
      assert_response :created
      assert_enqueued_email_with InquiryMailer, :new_inquiry, args: [ Inquiry.order(:id).last ]
    end
  end

  test "the queued email is delivered to the admin" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      perform_enqueued_jobs { submit }
      assert_response :created
      mail = ActionMailer::Base.deliveries.last
      assert_equal [ "studio@kiln.test" ], mail.to
      assert_equal [ "jane@example.com" ], mail.reply_to
    end
  end

  test "spam, too-fast and invalid submissions enqueue no email" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      assert_no_enqueued_emails do
        submit(VALID.merge(website: "http://spam.example"))
        submit(VALID.merge(started_at: (Time.current.to_f * 1000).to_i))
        submit({ name: "", email: "nope", message: "short" })
      end
    end
  end

  test "a failure to enqueue the email still returns 201 and saves the inquiry" do
    InquiryMailer.define_singleton_method(:new_inquiry) { |*| raise IOError, "queue unavailable" }
    assert_difference("Inquiry.count", 1) { submit }
    assert_response :created
    assert_equal "received", json["data"]["status"]
  ensure
    InquiryMailer.singleton_class.remove_method(:new_inquiry)
  end

  test "an SMTP failure while delivering still returns 201 and saves the inquiry" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      with_mail_fallback(false) do
        with_failing_delivery(error: Net::SMTPAuthenticationError.new("535 auth failed")) do
          assert_difference("Inquiry.count", 1) { perform_enqueued_jobs { submit } }
        end
      end
    end
    assert_response :created
    assert_equal "received", json["data"]["status"]
    assert_equal 1, FailingDelivery.calls
  end

  test "CORS allows the configured frontend origin only" do
    submit(VALID, headers: { "Origin" => "http://localhost:3000" })
    assert_equal "http://localhost:3000", response.headers["Access-Control-Allow-Origin"]

    submit(VALID, headers: { "Origin" => "http://evil.example" })
    assert_nil response.headers["Access-Control-Allow-Origin"]
  end

  test "CORS preflight from the frontend origin succeeds" do
    process :options, "/api/v1/inquiries", headers: {
      "Origin" => "http://localhost:3000",
      "Access-Control-Request-Method" => "POST",
      "Access-Control-Request-Headers" => "Content-Type"
    }
    assert_equal "http://localhost:3000", response.headers["Access-Control-Allow-Origin"]
    assert_match(/POST/, response.headers["Access-Control-Allow-Methods"].to_s)
  end
end
