# Email delivery settings, read only from environment variables (see .env.example).
# Loaded from config/application.rb so every environment file can use it.
# Never log or print the values returned here: they include the SMTP password.
module KilnMail
  DEFAULT_PORT = 587
  TIMEOUT_SECONDS = 10

  module_function

  # SMTP is used only when SMTP_ADDRESS is set (e.g. smtp.gmail.com).
  def smtp_configured?(env = ENV)
    env["SMTP_ADDRESS"].to_s.strip.present?
  end

  # Action Mailer smtp_settings. Gmail: smtp.gmail.com, port 587, STARTTLS,
  # plain authentication with the Gmail address and a 16-character app password.
  def smtp_settings(env = ENV)
    user = env["SMTP_USERNAME"].to_s.strip.presence
    {
      address: env["SMTP_ADDRESS"].to_s.strip,
      port: Integer(env["SMTP_PORT"].to_s.strip.presence || DEFAULT_PORT, exception: false) || DEFAULT_PORT,
      domain: env["SMTP_DOMAIN"].to_s.strip.presence,
      user_name: user,
      password: env["SMTP_PASSWORD"].presence,
      authentication: (env["SMTP_AUTHENTICATION"].to_s.strip.presence || "plain").to_sym.then { |a| a if user },
      enable_starttls_auto: flag(env["SMTP_ENABLE_STARTTLS"], default: true),
      open_timeout: TIMEOUT_SECONDS,
      read_timeout: TIMEOUT_SECONDS
    }.compact
  end

  # Parses "true"/"false"-style environment flags; anything else gives the default.
  def flag(value, default:)
    case value.to_s.strip.downcase
    when "true", "1", "yes", "on" then true
    when "false", "0", "no", "off" then false
    else default
    end
  end
end
