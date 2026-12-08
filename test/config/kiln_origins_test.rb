require "test_helper"
require "open3"
require "json"

class KilnOriginsTest < ActiveSupport::TestCase
  test "parses and normalizes comma-separated origins" do
    assert_equal %w[https://kiln.test https://www.kiln.test http://localhost:3000],
                 KilnOrigins.parse(" https://Kiln.test/ ,https://www.kiln.test:443,, http://localhost:3000 ", production: false)
    assert_equal [ "https://kiln.test:8443" ], KilnOrigins.parse("https://kiln.test:8443", production: true)
    assert_equal [ "https://kiln.test" ], KilnOrigins.parse("https://kiln.test, https://KILN.test", production: true)
    assert_equal [], KilnOrigins.parse(nil, production: true)
  end

  test "rejects anything that is not a bare http(s) origin" do
    [ "kiln.test", "ftp://kiln.test", "https://kiln.test/path", "https://kiln.test?x=1", "https://kiln.test/#a",
      "https://user:pass@kiln.test", "https://", "http://exa mple.com", "*" ].each do |bad|
      error = assert_raises(KilnOrigins::InvalidOrigin, bad) { KilnOrigins.parse(bad, production: false) }
      assert_match(/CORS_ALLOWED_ORIGINS entry/, error.message)
    end
  end

  test "production accepts only https origins" do
    error = assert_raises(KilnOrigins::InvalidOrigin) { KilnOrigins.parse("http://kiln.test", production: true) }
    assert_match(/must use https in production/, error.message)
    assert_raises(KilnOrigins::InvalidOrigin) { KilnOrigins.parse("http://localhost:3000", production: true) }
  end

  test "hosts are the origins' host names" do
    assert_equal %w[kiln.test localhost], KilnOrigins.hosts(%w[https://kiln.test http://kiln.test:8080 http://localhost:3000])
  end

  test "the development pattern matches loopback origins on any port and nothing else" do
    %w[http://localhost:3002 http://127.0.0.1:3000 http://[::1]:5173].each do |origin|
      assert_match KilnOrigins::LOCAL_DEV_ORIGIN, origin
    end
    %w[https://localhost:3002 http://localhost http://localhost.evil.test:3002 http://evil.test:3002
       http://localhost:3002.evil.test http://127.0.0.2:3000 http://localhost:3002/path].each do |origin|
      assert_no_match KilnOrigins::LOCAL_DEV_ORIGIN, origin
    end
  end
end

# Boots the real application in a child process to check which origins get CORS headers.
class CorsEnvironmentsTest < ActiveSupport::TestCase
  PROBE = <<~RUBY.freeze
    require File.expand_path("config/environment", Dir.pwd)
    preflight = lambda do |origin|
      env = Rack::MockRequest.env_for("/api/v1/inquiries", method: "OPTIONS", "HTTP_ORIGIN" => origin,
                                      "HTTP_ACCESS_CONTROL_REQUEST_METHOD" => "POST", "HTTP_HOST" => "localhost")
      Rails.application.call(env)[1]["access-control-allow-origin"]
    end
    origins = %w[http://localhost:3000 http://localhost:3002 http://127.0.0.1:4000 http://evil.test
                 http://localhost.evil.test:3002 https://kiln.test]
    puts JSON.generate(origins.to_h { |o| [ o, preflight.call(o) ] })
  RUBY

  def boot(rails_env, extra = {})
    env = PRODUCTION_BOOT_ENV.merge("RAILS_ENV" => rails_env, "RAILS_LOG_LEVEL" => "fatal",
                                    "CORS_ALLOWED_ORIGINS" => "http://localhost:3000",
                                    "TURNSTILE_SECRET_KEY" => nil, "TURNSTILE_EXPECTED_HOSTNAMES" => nil).merge(extra)
    Open3.capture3(env, RbConfig.ruby, "-e", PROBE, chdir: Rails.root.to_s)
  end

  test "development also allows the website from other local ports, nothing else" do
    out, err, status = boot("development")
    assert status.success?, "development boot failed: #{err.lines.first(5).join}"
    result = JSON.parse(out.lines.last)

    assert_equal "http://localhost:3000", result["http://localhost:3000"]
    assert_equal "http://localhost:3002", result["http://localhost:3002"], "the :3002 preview must be allowed"
    assert_equal "http://127.0.0.1:4000", result["http://127.0.0.1:4000"]
    assert_nil result["http://evil.test"]
    assert_nil result["http://localhost.evil.test:3002"]
    assert_nil result["https://kiln.test"]
  end

  test "production allows only the configured https origins" do
    out, err, status = boot("production", "SECRET_KEY_BASE_DUMMY" => "1", "APP_HOST" => "localhost",
                                          "CORS_ALLOWED_ORIGINS" => "https://kiln.test",
                                          "TURNSTILE_SECRET_KEY" => "not-a-real-secret-for-boot-test")
    assert status.success?, "production boot failed: #{err.lines.first(5).join}"
    result = JSON.parse(out.lines.last)

    assert_equal "https://kiln.test", result["https://kiln.test"]
    %w[http://localhost:3000 http://localhost:3002 http://127.0.0.1:4000 http://evil.test].each do |origin|
      assert_nil result[origin], "#{origin} must not be allowed in production"
    end
  end

  test "production refuses to boot with an http or malformed origin" do
    { "http://kiln.test" => "must use https in production",
      "https://kiln.test/contact" => "is not an origin" }.each do |origins, message|
      _out, err, status = boot("production", "SECRET_KEY_BASE_DUMMY" => "1", "APP_HOST" => "localhost",
                                             "CORS_ALLOWED_ORIGINS" => origins,
                                             "TURNSTILE_SECRET_KEY" => "not-a-real-secret-for-boot-test")
      assert_not status.success?, "booted with CORS_ALLOWED_ORIGINS=#{origins}"
      assert_includes err, message
    end
  end
end
