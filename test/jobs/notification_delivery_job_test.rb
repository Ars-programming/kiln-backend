require "test_helper"

class NotificationDeliveryJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper
  include MailTestHelpers

  setup do
    ActionMailer::Base.deliveries.clear
    @inquiry = inquiries(:pending_website)
    @fallback_dir = Dir.mktmpdir("kiln-mails")
  end

  teardown { FileUtils.rm_rf(@fallback_dir) }

  def notify
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test", "SMTP_PASSWORD" => MailTestHelpers::SECRET) do
      perform_enqueued_jobs { InquiryMailer.new_inquiry(@inquiry).deliver_later }
    end
  end

  def saved_files = Dir.children(@fallback_dir)

  # perform_enqueued_jobs wraps errors raised by jobs in Minitest::UnexpectedError.
  def assert_job_raises(error_class, &block)
    wrapped = assert_raises(Minitest::UnexpectedError, &block)
    assert_kind_of error_class, wrapped.error
  end

  test "deliver_later uses NotificationDeliveryJob and delivers on success" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      assert_enqueued_with(job: NotificationDeliveryJob) { InquiryMailer.new_inquiry(@inquiry).deliver_later }
    end
    with_mail_fallback(true, dir: @fallback_dir) do
      with_failing_delivery(error: nil) { notify }
    end
    assert_equal 1, FailingDelivery.calls
    assert_equal [ "studio@kiln.test" ], ActionMailer::Base.deliveries.last.to
    assert_empty saved_files
  end

  test "a temporary error is retried and then delivered" do
    with_mail_fallback(true, dir: @fallback_dir) do
      with_failing_delivery(error: Net::OpenTimeout, failures: 2) { notify }
    end
    assert_equal 3, FailingDelivery.calls
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_empty saved_files
  end

  test "a persistent temporary error is retried, then saved to a file with a safe log line" do
    logs = capture_logs do
      with_mail_fallback(true, dir: @fallback_dir) do
        with_failing_delivery(error: Errno::ECONNREFUSED) { notify }
      end
    end
    assert_equal NotificationDeliveryJob::ATTEMPTS, FailingDelivery.calls
    assert_empty ActionMailer::Base.deliveries
    assert_equal 1, saved_files.size
    assert_match(/\A\d{8}-\d{6}-new_inquiry-\h{8}\.eml\z/, saved_files.first)

    eml = File.read(File.join(@fallback_dir, saved_files.first))
    assert_includes eml, "To: studio@kiln.test"
    assert_includes eml, "Reply-To: #{@inquiry.email}"

    assert_match(/\[Mail\] InquiryMailer#new_inquiry id=#{@inquiry.id} not delivered \(Errno::ECONNREFUSED\) after 4 attempt/, logs)
    assert_includes logs, saved_files.first
    assert_not_includes logs, MailTestHelpers::SECRET
    assert_not_includes logs, @inquiry.message
  end

  test "an authentication error is not retried and is saved immediately" do
    error = Net::SMTPAuthenticationError.new("535 5.7.8 Username and Password not accepted")
    logs = capture_logs do
      with_mail_fallback(true, dir: @fallback_dir) do
        with_failing_delivery(error: error) { notify }
      end
    end
    assert_equal 1, FailingDelivery.calls
    assert_equal 1, saved_files.size
    assert_includes logs, "(Net::SMTPAuthenticationError) after 1 attempt"
    assert_not_includes logs, "Username and Password not accepted"
    assert_not_includes logs, MailTestHelpers::SECRET
  end

  test "with the fallback off, a permanent error is raised and nothing is saved" do
    with_mail_fallback(false, dir: @fallback_dir) do
      with_failing_delivery(error: Net::SMTPAuthenticationError.new("535 auth failed")) do
        assert_job_raises(Net::SMTPAuthenticationError) { notify }
      end
    end
    assert_equal 1, FailingDelivery.calls
    assert_empty saved_files
  end

  test "with the fallback off, a temporary error is raised after the retries" do
    with_mail_fallback(false, dir: @fallback_dir) do
      with_failing_delivery(error: Net::ReadTimeout) do
        assert_job_raises(Net::ReadTimeout) { notify }
      end
    end
    assert_equal NotificationDeliveryJob::ATTEMPTS, FailingDelivery.calls
    assert_empty saved_files
  end
end
