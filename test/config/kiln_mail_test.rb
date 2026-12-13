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

  test "production_errors: complete Gmail settings with a recipient pass" do
    assert_empty KilnMail.production_errors(GMAIL.merge("ADMIN_NOTIFICATION_EMAIL" => "studio@gmail.com"))
    assert_empty KilnMail.production_errors(GMAIL.merge("ADMIN_NOTIFICATION_EMAIL" => "a@kiln.test, b@kiln.test"))
    # An SMTP relay without authentication is allowed.
    assert_empty KilnMail.production_errors({ "SMTP_ADDRESS" => "relay.kiln.test", "ADMIN_NOTIFICATION_EMAIL" => "a@kiln.test" })
  end

  test "production_errors: names every missing or invalid setting, never a value" do
    errors = KilnMail.production_errors({})
    assert_equal [ "ADMIN_NOTIFICATION_EMAIL must be set (where new-inquiry emails are sent)",
                   "SMTP_ADDRESS must be set (e.g. smtp.gmail.com)" ], errors

    invalid = KilnMail.production_errors(GMAIL.merge("ADMIN_NOTIFICATION_EMAIL" => "studio@gmail.com, not-an-email"))
    assert_equal [ "ADMIN_NOTIFICATION_EMAIL must contain only valid email addresses (comma-separated)" ], invalid
    assert invalid.none? { |e| e.include?("not-an-email") }

    assert_equal [ "SMTP_PASSWORD must be set when SMTP_USERNAME is set" ],
                 KilnMail.production_errors(GMAIL.merge("ADMIN_NOTIFICATION_EMAIL" => "a@kiln.test", "SMTP_PASSWORD" => " "))
    assert_equal [ "SMTP_USERNAME must be set when SMTP_PASSWORD is set" ],
                 KilnMail.production_errors(GMAIL.merge("ADMIN_NOTIFICATION_EMAIL" => "a@kiln.test", "SMTP_USERNAME" => ""))
  end

  test "MAIL_DELIVERY_DISABLED switches the email checks off only when set to a true value" do
    assert KilnMail.delivery_disabled?({ "MAIL_DELIVERY_DISABLED" => "true" })
    assert KilnMail.delivery_disabled?({ "MAIL_DELIVERY_DISABLED" => " 1 " })
    assert_not KilnMail.delivery_disabled?({})
    assert_not KilnMail.delivery_disabled?({ "MAIL_DELIVERY_DISABLED" => "false" })
    assert_not KilnMail.delivery_disabled?({ "MAIL_DELIVERY_DISABLED" => "maybe" })
    assert_empty KilnMail.production_errors({ "MAIL_DELIVERY_DISABLED" => "true" })
    assert_not_empty KilnMail.production_errors({ "MAIL_DELIVERY_DISABLED" => "maybe" })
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
