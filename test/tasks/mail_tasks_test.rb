require "test_helper"
require "rake"

class MailTasksTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  include MailTestHelpers

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("mail:check")
    Rake::Task["mail:check"].reenable
    Rake::Task["mail:test"].reenable
  end

  SECRETS = {
    "SMTP_ADDRESS" => "smtp.secret-host.example", "SMTP_PORT" => "587",
    "SMTP_USERNAME" => "secret.user@gmail.com", "SMTP_PASSWORD" => "abcd efgh ijkl mnop",
    "MAIL_FROM" => "KILN <secret.user@gmail.com>", "ADMIN_NOTIFICATION_EMAIL" => "secret.admin@example.com"
  }.freeze

  test "mail:check prints true/false only, never the values" do
    out, = capture_io { with_env(SECRETS) { Rake::Task["mail:check"].invoke } }
    SECRETS.each_value { |value| assert_not_includes out, value }
    assert_not_includes out, "secret"
    assert_match(/SMTP_PASSWORD contains spaces \(remove them\)\s+true/, out)
    assert_match(/Sender matches SMTP_USERNAME \(needed for Gmail\)\s+true/, out)
  end

  test "mail:test reports an authentication failure with a hint and no secrets" do
    error = Net::SMTPAuthenticationError.new("535 5.7.8 secret.user@gmail.com rejected")
    out, err = capture_io do
      with_env(SECRETS) do
        with_failing_delivery(error: error) do
          assert_raises(SystemExit) { Rake::Task["mail:test"].invoke }
        end
      end
    end
    output = out + err
    assert_includes output, "Failed (Net::SMTPAuthenticationError): authentication failed"
    assert_not_includes output, "secret"
  end

  test "mail:test sends one email to ADMIN_NOTIFICATION_EMAIL" do
    with_env(SECRETS) do
      capture_io { assert_emails(1) { Rake::Task["mail:test"].invoke } }
    end
    assert_equal [ "secret.admin@example.com" ], ActionMailer::Base.deliveries.last.to
  end
end
