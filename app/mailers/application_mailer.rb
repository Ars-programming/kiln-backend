class ApplicationMailer < ActionMailer::Base
  default from: -> { ApplicationMailer.default_from }
  layout "mailer"

  # MAIL_FROM if set. Otherwise the SMTP login when it is an email address (Gmail only
  # sends From the signed-in account or a verified alias), else a no-reply address.
  def self.default_from
    return ENV["MAIL_FROM"].strip if ENV["MAIL_FROM"].present?

    user = ENV["SMTP_USERNAME"].to_s.strip
    return "KILN Website <#{user}>" if user.match?(URI::MailTo::EMAIL_REGEXP)

    "KILN Website <no-reply@#{ENV['APP_HOST'].presence || 'localhost'}>"
  end
end
