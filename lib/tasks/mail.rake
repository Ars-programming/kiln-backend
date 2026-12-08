# Email diagnostics. These tasks never print SMTP credentials or other .env values.
namespace :mail do
  desc "Show which email settings are present (true/false only, never values)"
  task check: :environment do
    present = ->(key) { ENV[key].to_s.strip.present? }
    email = ->(value) { value.to_s.strip.match?(URI::MailTo::EMAIL_REGEXP) }
    sender = ApplicationMailer.default_from # loads Action Mailer (and the mail gem) first
    from_address = begin
      Mail::Address.new(sender).address
    rescue StandardError
      nil
    end
    username = ENV["SMTP_USERNAME"].to_s.strip

    rows = {
      "SMTP_ADDRESS set" => present.("SMTP_ADDRESS"),
      "SMTP_PORT set" => present.("SMTP_PORT"),
      "SMTP_USERNAME set" => present.("SMTP_USERNAME"),
      "SMTP_USERNAME is an email address" => email.(username),
      "SMTP_PASSWORD set" => present.("SMTP_PASSWORD"),
      "SMTP_PASSWORD contains spaces (remove them)" => ENV["SMTP_PASSWORD"].to_s.match?(/\s/),
      "MAIL_FROM set" => present.("MAIL_FROM"),
      "Sender address is a valid email" => email.(from_address),
      "Sender matches SMTP_USERNAME (needed for Gmail)" => username.present? && from_address.to_s.casecmp?(username),
      "ADMIN_NOTIFICATION_EMAIL set" => present.("ADMIN_NOTIFICATION_EMAIL"),
      "ADMIN_NOTIFICATION_EMAIL is a valid email" => email.(ENV["ADMIN_NOTIFICATION_EMAIL"]),
      "File fallback for failed deliveries" => Rails.configuration.x.mail_file_fallback == true
    }
    width = rows.keys.map(&:length).max
    rows.each { |label, value| puts "#{label.ljust(width)}  #{value}" }
    puts "#{'Delivery method'.ljust(width)}  #{ActionMailer::Base.delivery_method}"
  end

  desc "Send one test email to ADMIN_NOTIFICATION_EMAIL now and report the result"
  task test: :environment do
    to = ENV["ADMIN_NOTIFICATION_EMAIL"].to_s.strip
    abort "ADMIN_NOTIFICATION_EMAIL is not set in .env" if to.empty?

    method = ActionMailer::Base.delivery_method
    begin
      SystemMailer.smtp_test(to: to).deliver_now
    rescue Net::SMTPAuthenticationError => e
      abort "Failed (#{e.class}): authentication failed. Check SMTP_USERNAME (your full Gmail address) " \
            "and SMTP_PASSWORD (the 16-character app password, without spaces), and that 2-Step Verification is on."
    rescue Net::SMTPFatalError, Net::SMTPSyntaxError, Net::SMTPUnknownError => e
      abort "Failed (#{e.class}): the server rejected the message. Check that MAIL_FROM uses your Gmail address."
    rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET,
           Errno::ETIMEDOUT, Errno::EHOSTUNREACH, Errno::ENETUNREACH => e
      abort "Failed (#{e.class}): could not reach the SMTP server. Check SMTP_ADDRESS (smtp.gmail.com), " \
            "SMTP_PORT (587) and your internet connection or firewall."
    rescue OpenSSL::SSL::SSLError => e
      abort "Failed (#{e.class}): TLS problem. Use SMTP_PORT=587 with SMTP_ENABLE_STARTTLS=true."
    rescue StandardError => e
      abort "Failed (#{e.class}): the email could not be sent."
    end

    if method == :smtp
      puts "Delivered: test email accepted by the SMTP server for ADMIN_NOTIFICATION_EMAIL. Check that inbox (and Spam)."
    else
      puts "Not sent by SMTP: delivery method is #{method} (SMTP_ADDRESS is empty). The email was saved to tmp/mails."
    end
  end
end
