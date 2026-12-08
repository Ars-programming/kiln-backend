# Operational emails (currently only the `bin/rails mail:test` check).
class SystemMailer < ApplicationMailer
  def smtp_test(to:)
    mail(to: to, subject: "KILN: test email", content_type: "text/plain",
         body: "This is a test from the KILN backend (bin/rails mail:test).\n" \
               "If you can read this, new-inquiry notifications can be delivered.\n")
  end
end
