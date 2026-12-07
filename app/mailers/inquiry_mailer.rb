# Notifies the studio when a visitor submits the contact form.
# Recipient comes from ADMIN_NOTIFICATION_EMAIL; nothing is sent when it is blank.
class InquiryMailer < ApplicationMailer
  def new_inquiry(inquiry)
    @inquiry = inquiry
    recipient = ENV["ADMIN_NOTIFICATION_EMAIL"].to_s.strip

    if recipient.empty?
      Rails.logger.warn("[InquiryMailer] ADMIN_NOTIFICATION_EMAIL is not set; skipping notification for inquiry ##{inquiry.id}")
      return
    end

    mail(
      to: recipient,
      reply_to: inquiry.email,
      subject: "New inquiry from #{inquiry.name.to_s.gsub(/[\r\n]+/, ' ').squish.first(100)}"
    )
  end
end
