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

  def boot_production(app_host)
    env = {
      "RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1",
      "CORS_ALLOWED_ORIGINS" => "https://kiln.test", "APP_HOST" => app_host,
      "RAILS_LOG_LEVEL" => "fatal", "TRUSTED_PROXIES" => nil
    }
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

  test "production refuses to boot without APP_HOST" do
    [ nil, "", " , " ].each do |value|
      _out, err, status = boot_production(value)
      assert_not status.success?, "booted with APP_HOST=#{value.inspect}"
      assert_includes err, "APP_HOST must be set in production"
    end
  end
end
