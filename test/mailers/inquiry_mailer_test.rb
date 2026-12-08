require "test_helper"

class InquiryMailerTest < ActionMailer::TestCase
  def inquiry(attrs = {})
    Inquiry.create!({ name: "Jane Doe", email: "jane@example.com", phone: "+1 555 0100", company: "Acme",
                      service: "Website", budget: "10k", message: "Hello KILN,\nplease build our site.",
                      ip_address: "203.0.113.9", user_agent: "SecretBrowser/1.0" }.merge(attrs))
  end

  test "new_inquiry goes to the admin with the visitor as reply-to" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test", "MAIL_FROM" => "KILN <no-reply@kiln.test>") do
      mail = InquiryMailer.new_inquiry(inquiry)
      assert_emails(1) { mail.deliver_now }

      assert_equal [ "studio@kiln.test" ], mail.to
      assert_equal [ "no-reply@kiln.test" ], mail.from
      assert_equal [ "jane@example.com" ], mail.reply_to
      assert_equal "New inquiry from Jane Doe", mail.subject

      text = mail.text_part.body.to_s
      html = mail.html_part.body.to_s
      [ "Jane Doe", "jane@example.com", "+1 555 0100", "Acme", "Website", "10k", "please build our site." ].each do |value|
        assert_includes text, value
        assert_includes html, value
      end
    end
  end

  test "never includes IP address or user agent" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      mail = InquiryMailer.new_inquiry(inquiry)
      mail.deliver_now
      body = mail.body.encoded
      assert_not_includes body, "203.0.113.9"
      assert_not_includes body, "SecretBrowser"
    end
  end

  test "escapes HTML in visitor input" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      mail = InquiryMailer.new_inquiry(inquiry(name: "<b>Eve</b>", message: "Hi <script>alert(1)</script> there, thanks"))
      mail.deliver_now
      html = mail.html_part.body.to_s
      assert_not_includes html, "<script>"
      assert_includes html, "&lt;script&gt;"
      assert_not_includes html, "<b>Eve</b>"
    end
  end

  test "subject cannot carry newlines" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test") do
      record = inquiry
      record.name = "Jane\r\nBcc: victim@example.com"
      mail = InquiryMailer.new_inquiry(record)
      assert_equal "New inquiry from Jane Bcc: victim@example.com", mail.subject
      assert_nil mail.bcc
    end
  end

  test "skips sending when ADMIN_NOTIFICATION_EMAIL is blank" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "") do
      assert_no_emails { InquiryMailer.new_inquiry(inquiry).deliver_now }
    end
  end

  test "falls back to a no-reply sender when MAIL_FROM and SMTP_USERNAME are blank" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test", "MAIL_FROM" => "", "SMTP_USERNAME" => "", "APP_HOST" => "") do
      assert_equal [ "no-reply@localhost" ], InquiryMailer.new_inquiry(inquiry).from
    end
  end

  test "without MAIL_FROM the sender is the SMTP login (Gmail sends only from the signed-in account)" do
    with_env("ADMIN_NOTIFICATION_EMAIL" => "studio@kiln.test", "MAIL_FROM" => "", "SMTP_USERNAME" => "studio@gmail.com") do
      mail = InquiryMailer.new_inquiry(inquiry)
      assert_equal [ "studio@gmail.com" ], mail.from
      assert_equal [ "jane@example.com" ], mail.reply_to
    end
  end

  test "smtp_test sends a plain-text check to the given address" do
    mail = SystemMailer.smtp_test(to: "studio@kiln.test")
    assert_emails(1) { mail.deliver_now }
    assert_equal [ "studio@kiln.test" ], mail.to
    assert_equal "KILN: test email", mail.subject
    assert_includes mail.body.to_s, "bin/rails mail:test"
  end
end
