require "test_helper"

class KilnMailTest < ActiveSupport::TestCase
  GMAIL = {
    "SMTP_ADDRESS" => "smtp.gmail.com", "SMTP_PORT" => "587", "SMTP_DOMAIN" => "gmail.com",
    "SMTP_USERNAME" => "studio@gmail.com", "SMTP_PASSWORD" => "abcdabcdabcdabcd",
    "SMTP_AUTHENTICATION" => "plain", "SMTP_ENABLE_STARTTLS" => "true"
  }.freeze

  test "Gmail settings: STARTTLS on 587, plain auth, 10 second timeouts" do
    assert KilnMail.smtp_configured?(GMAIL)
    assert_equal({ address: "smtp.gmail.com", port: 587, domain: "gmail.com", user_name: "studio@gmail.com",
                   password: "abcdabcdabcdabcd", authentication: :plain, enable_starttls_auto: true,
                   open_timeout: 10, read_timeout: 10 }, KilnMail.smtp_settings(GMAIL))
  end

  test "defaults: port 587 and STARTTLS when unset or invalid" do
    settings = KilnMail.smtp_settings(GMAIL.merge("SMTP_PORT" => "abc", "SMTP_ENABLE_STARTTLS" => ""))
    assert_equal 587, settings[:port]
    assert settings[:enable_starttls_auto]
  end

  test "no authentication without a username" do
    settings = KilnMail.smtp_settings(GMAIL.except("SMTP_USERNAME", "SMTP_PASSWORD"))
    assert_not settings.key?(:authentication)
    assert_not settings.key?(:user_name)
    assert_not settings.key?(:password)
  end

  test "SMTP is not configured without SMTP_ADDRESS" do
    assert_not KilnMail.smtp_configured?({})
    assert_not KilnMail.smtp_configured?({ "SMTP_ADDRESS" => "  " })
  end

  test "flags" do
    assert KilnMail.flag("TRUE", default: false)
    assert_not KilnMail.flag("false", default: true)
    assert KilnMail.flag(nil, default: true)
    assert_not KilnMail.flag("maybe", default: false)
  end

  test "test environment never uses real SMTP and has the fallback off by default" do
    assert_equal :test, ActionMailer::Base.delivery_method
    assert_equal NotificationDeliveryJob, ActionMailer::Base.delivery_job
    assert_not Rails.configuration.x.mail_file_fallback unless ENV.key?("MAIL_FILE_FALLBACK")
  end
end
