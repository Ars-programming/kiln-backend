class ApplicationMailer < ActionMailer::Base
  default from: -> { ApplicationMailer.default_from }
  layout "mailer"

  def self.default_from
    ENV["MAIL_FROM"].presence || "KILN Website <no-reply@#{ENV['APP_HOST'].presence || 'localhost'}>"
  end
end
