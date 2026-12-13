require "test_helper"
require "open3"
require "json"

# Boots the real production configuration in a child process (no database access is
# needed) and checks Host header protection. Runs the same way locally and in CI.
class ProductionHostsTest < ActiveSupport::TestCase
  PROBE = <<~RUBY.freeze
    require File.expand_path("config/environment", Dir.pwd)
    request = lambda do |url|
      uri = URI(url)
      Rack::MockRequest.new(Rails.application).get(url, "HTTP_HOST" => uri.host).status
    end
    puts JSON.generate(
      allowed: request.call("https://api.kiln.test/up"),
      subdomain_api: request.call("https://eu.kiln-api.test/api/v1/no-such-route"),
      allowed_api: request.call("https://api.kiln.test/api/v1/no-such-route"),
      foreign_api: request.call("https://evil.test/api/v1/inquiries"),
      foreign_subdomain_api: request.call("https://api.kiln.test.evil.test/api/v1/inquiries"),
      foreign_up: request.call("http://10.0.0.5/up"),
      hosts: Rails.application.config.hosts.map(&:to_s)
    )
  RUBY

  def boot_production(app_host, extra_env = {})
    env = PRODUCTION_BOOT_ENV.merge(
      "RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1",
      "CORS_ALLOWED_ORIGINS" => "https://kiln.test", "APP_HOST" => app_host,
      "RAILS_LOG_LEVEL" => "fatal", "TRUSTED_PROXIES" => nil,
      "TURNSTILE_SECRET_KEY" => "not-a-real-secret-for-boot-test", "TURNSTILE_EXPECTED_HOSTNAMES" => nil
    ).merge(extra_env)
    Open3.capture3(env, RbConfig.ruby, "-e", PROBE, chdir: Rails.root.to_s)
  end

  test "KilnHosts parses comma-separated APP_HOST" do
    env = { "APP_HOST" => " api.kiln.test , .kiln-api.test ,, " }
    assert_equal %w[api.kiln.test .kiln-api.test], KilnHosts.list(env)
    assert_equal "api.kiln.test", KilnHosts.primary(env)
    assert_equal "kiln-api.test", KilnHosts.primary({ "APP_HOST" => ".kiln-api.test" })
    assert_equal [], KilnHosts.list({})
    assert_nil KilnHosts.primary({ "APP_HOST" => " " })
  end

  test "production accepts only APP_HOST hosts, but /up is always reachable" do
    out, err, status = boot_production("api.kiln.test, .kiln-api.test")
    assert status.success?, "production boot failed: #{err.lines.first(5).join}"
    result = JSON.parse(out.lines.last)

    assert_equal %w[api.kiln.test .kiln-api.test], result["hosts"]
    assert_equal 200, result["allowed"]
    assert_equal 404, result["subdomain_api"]
    assert_equal 404, result["allowed_api"]
    assert_equal 403, result["foreign_api"]
    assert_equal 403, result["foreign_subdomain_api"]
    assert_equal 200, result["foreign_up"], "health check must work by IP over plain HTTP"
  end

  test "production refuses to boot without a real Turnstile secret key" do
    { nil => "TURNSTILE_SECRET_KEY must be set in production",
      "" => "TURNSTILE_SECRET_KEY must be set in production",
      "1x0000000000000000000000000000000AA" => "is a Cloudflare test key" }.each do |secret, message|
      _out, err, status = boot_production("api.kiln.test", "TURNSTILE_SECRET_KEY" => secret)
      assert_not status.success?, "booted with TURNSTILE_SECRET_KEY=#{secret.inspect}"
      assert_includes err, message
    end
  end

  test "production refuses to boot without email configuration, naming each missing setting" do
    _out, err, status = boot_production("api.kiln.test", "ADMIN_NOTIFICATION_EMAIL" => nil, "SMTP_ADDRESS" => "")
    assert_not status.success?, "booted without ADMIN_NOTIFICATION_EMAIL and SMTP_ADDRESS"
    assert_includes err, "Email is not configured for production"
    assert_includes err, "ADMIN_NOTIFICATION_EMAIL must be set"
    assert_includes err, "SMTP_ADDRESS must be set"

    _out, err, status = boot_production("api.kiln.test", "SMTP_USERNAME" => "studio@gmail.com", "SMTP_PASSWORD" => nil)
    assert_not status.success?, "booted with SMTP_USERNAME but no SMTP_PASSWORD"
    assert_includes err, "SMTP_PASSWORD must be set when SMTP_USERNAME is set"
    assert_not_includes err, "studio@gmail.com", "values must never appear in the error"

    _out, err, status = boot_production("api.kiln.test", "SMTP_USERNAME" => "studio@gmail.com",
                                                         "SMTP_PASSWORD" => "app-password-for-boot-test")
    assert status.success?, "production boot with complete email settings failed: #{err.lines.first(3).join}"
  end

  test "production boots without email only when MAIL_DELIVERY_DISABLED is set, and then sends nothing" do
    probe = 'require File.expand_path("config/environment", Dir.pwd); p ActionMailer::Base.perform_deliveries'
    env = PRODUCTION_BOOT_ENV.merge("RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1", "APP_HOST" => "api.kiln.test",
            "CORS_ALLOWED_ORIGINS" => "https://kiln.test", "RAILS_LOG_LEVEL" => "fatal",
            "TURNSTILE_SECRET_KEY" => "not-a-real-secret-for-boot-test", "TURNSTILE_EXPECTED_HOSTNAMES" => nil,
            "ADMIN_NOTIFICATION_EMAIL" => nil, "SMTP_ADDRESS" => nil, "MAIL_DELIVERY_DISABLED" => "true")
    out, err, status = Open3.capture3(env, RbConfig.ruby, "-e", probe, chdir: Rails.root.to_s)
    assert status.success?, "production boot with MAIL_DELIVERY_DISABLED failed: #{err.lines.first(3).join}"
    assert_equal "false", out.lines.last.strip

    out, _err, status = Open3.capture3(PRODUCTION_BOOT_ENV.merge(env.slice("RAILS_ENV", "SECRET_KEY_BASE_DUMMY", "APP_HOST",
                                         "CORS_ALLOWED_ORIGINS", "RAILS_LOG_LEVEL", "TURNSTILE_SECRET_KEY")),
                                       RbConfig.ruby, "-e", probe, chdir: Rails.root.to_s)
    assert status.success?
    assert_equal "true", out.lines.last.strip, "with email configured, deliveries stay on"
  end

  test "production expects Turnstile tokens from the website hosts in CORS_ALLOWED_ORIGINS" do
    probe = 'require File.expand_path("config/environment", Dir.pwd); puts Rails.configuration.x.turnstile.expected_hostnames.join(",")'
    env = PRODUCTION_BOOT_ENV.merge("RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1", "APP_HOST" => "api.kiln.test",
            "CORS_ALLOWED_ORIGINS" => "https://kiln.test, https://www.kiln.test", "RAILS_LOG_LEVEL" => "fatal",
            "TURNSTILE_SECRET_KEY" => "not-a-real-secret-for-boot-test", "TURNSTILE_EXPECTED_HOSTNAMES" => nil)
    out, err, status = Open3.capture3(env, RbConfig.ruby, "-e", probe, chdir: Rails.root.to_s)
    assert status.success?, err.lines.first(3).join
    assert_equal "kiln.test,www.kiln.test", out.lines.last.strip

    out, _err, _status = Open3.capture3(env.merge("TURNSTILE_EXPECTED_HOSTNAMES" => "Kiln.Test"), RbConfig.ruby, "-e", probe,
                                        chdir: Rails.root.to_s)
    assert_equal "kiln.test", out.lines.last.strip
  end

  test "a missing action is tolerated only outside production with an explicit Cloudflare test secret" do
    probe = 'require File.expand_path("config/environment", Dir.pwd); p Rails.configuration.x.turnstile.allow_missing_action'
    base = PRODUCTION_BOOT_ENV.merge("SECRET_KEY_BASE_DUMMY" => "1", "APP_HOST" => "api.kiln.test",
                                     "CORS_ALLOWED_ORIGINS" => "https://kiln.test",
                                     "RAILS_LOG_LEVEL" => "fatal", "TURNSTILE_EXPECTED_HOSTNAMES" => nil)
    allowed = lambda do |rails_env, secret|
      out, err, status = Open3.capture3(base.merge("RAILS_ENV" => rails_env, "TURNSTILE_SECRET_KEY" => secret),
                                        RbConfig.ruby, "-e", probe, chdir: Rails.root.to_s)
      assert status.success?, "#{rails_env} boot failed: #{err.lines.first(3).join}"
      out.lines.last.strip
    end

    assert_equal "true", allowed.call("development", "1x0000000000000000000000000000000AA")
    assert_equal "true", allowed.call("development", " 2x0000000000000000000000000000000AA ")
    assert_equal "false", allowed.call("development", "not-a-real-secret-for-boot-test")
    assert_equal "false", allowed.call("development", nil)
    assert_equal "false", allowed.call("production", "not-a-real-secret-for-boot-test")
  end

  test "production refuses to boot without APP_HOST" do
    [ nil, "", " , " ].each do |value|
      _out, err, status = boot_production(value)
      assert_not status.success?, "booted with APP_HOST=#{value.inspect}"
      assert_includes err, "APP_HOST must be set in production"
    end
  end
end
