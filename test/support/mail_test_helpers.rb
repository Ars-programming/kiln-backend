require "net/smtp"

# A fake Action Mailer delivery method that raises the given error a number of times
# before succeeding. No network is used.
class FailingDelivery
  class << self
    attr_accessor :error, :failures_left, :calls

    def reset!(error: nil, failures: Float::INFINITY)
      self.error = error
      self.failures_left = failures
      self.calls = 0
    end
  end

  def initialize(_settings); end

  def deliver!(mail)
    self.class.calls += 1
    if self.class.error && self.class.failures_left.positive?
      self.class.failures_left -= 1
      raise self.class.error
    end
    ActionMailer::Base.deliveries << mail
  end
end
ActionMailer::Base.add_delivery_method :failing, FailingDelivery

module MailTestHelpers
  SECRET = "never-log-this-app-password".freeze

  # Runs the block with every mailer delivering through FailingDelivery.
  def with_failing_delivery(error:, failures: Float::INFINITY)
    FailingDelivery.reset!(error: error, failures: failures)
    original = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :failing
    yield
  ensure
    ActionMailer::Base.delivery_method = original
  end

  # Temporarily sets the file fallback flag and directory.
  def with_mail_fallback(enabled, dir: nil)
    x = Rails.configuration.x
    original = [ x.mail_file_fallback, x.mail_fallback_dir ]
    x.mail_file_fallback = enabled
    x.mail_fallback_dir = dir
    yield
  ensure
    x.mail_file_fallback, x.mail_fallback_dir = original
  end

  # Captures everything written to the Rails and Active Job loggers.
  def capture_logs
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    originals = [ Rails.logger, ActiveJob::Base.logger ]
    Rails.logger = ActiveJob::Base.logger = logger
    yield
    io.string
  ensure
    Rails.logger, ActiveJob::Base.logger = originals
  end
end
