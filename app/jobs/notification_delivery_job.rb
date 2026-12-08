require "net/smtp"

# Delivers emails sent with deliver_later (configured as Action Mailer's delivery_job).
#
# - Temporary network/SMTP problems are retried with increasing waits.
# - Permanent SMTP errors (wrong app password, rejected sender...) are not retried.
# - When delivery finally fails and config.x.mail_file_fallback is on, the message is
#   saved as an .eml file in tmp/mails/undelivered and a warning is logged; otherwise
#   the error is raised so the failed job stays visible (production, Solid Queue).
#
# Log lines contain only the error class, the mailer, the record id and the file name:
# never SMTP credentials, server responses or message contents.
class NotificationDeliveryJob < ActionMailer::MailDeliveryJob
  TRANSIENT_ERRORS = [
    Net::OpenTimeout, Net::ReadTimeout, Net::SMTPServerBusy,
    Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::ETIMEDOUT, Errno::EHOSTUNREACH, Errno::ENETUNREACH,
    SocketError, EOFError, OpenSSL::SSL::SSLError
  ].freeze
  PERMANENT_ERRORS = [
    Net::SMTPAuthenticationError, Net::SMTPFatalError, Net::SMTPSyntaxError, Net::SMTPUnknownError
  ].freeze
  ATTEMPTS = 4 # first try + 3 retries (waits of roughly 3s, 18s, 83s)

  retry_on(*TRANSIENT_ERRORS, wait: :polynomially_longer, attempts: ATTEMPTS) do |job, error|
    job.handle_undeliverable(error)
  end
  rescue_from(*PERMANENT_ERRORS) { |error| handle_undeliverable(error) }

  def self.fallback_dir
    Rails.configuration.x.mail_fallback_dir || Rails.root.join("tmp/mails/undelivered")
  end

  def handle_undeliverable(error)
    raise error unless Rails.configuration.x.mail_file_fallback

    file = save_to_file
    Rails.logger.warn("[Mail] #{label} not delivered (#{error.class}) after #{executions} attempt(s); " \
                      "saved to tmp file #{file || '(could not be saved)'}")
  end

  private
    def label
      mailer, mail_method, _delivery, options = arguments
      record = Array(options&.dig(:args)).first
      id = record.respond_to?(:id) ? " id=#{record.id}" : ""
      "#{mailer}##{mail_method}#{id}"
    end

    def save_to_file
      mailer, mail_method, _delivery, options = arguments
      options ||= {}
      mailer_class = options[:params] ? mailer.constantize.with(options[:params]) : mailer.constantize
      message = mailer_class.public_send(mail_method, *Array(options[:args]), **(options[:kwargs] || {})).message
      return if message.to.blank?

      dir = Pathname(self.class.fallback_dir)
      FileUtils.mkdir_p(dir)
      name = "#{Time.now.utc.strftime('%Y%m%d-%H%M%S')}-#{mail_method}-#{SecureRandom.hex(4)}.eml"
      File.binwrite(dir.join(name), message.to_s)
      name
    rescue StandardError => e
      Rails.logger.error("[Mail] could not save undelivered #{label} (#{e.class})")
      nil
    end
end
