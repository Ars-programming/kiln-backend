require "test_helper"
require "open3"
require "json"

class KilnProxiesTest < ActiveSupport::TestCase
  test "nothing extra is trusted by default" do
    assert_empty KilnProxies.extra({})
    assert_empty KilnProxies.extra({ "TRUST_CLOUDFLARE_PROXIES" => "false", "TRUSTED_PROXIES" => " , " })
  end

  test "TRUSTED_PROXIES accepts IPs and CIDR ranges" do
    extra = KilnProxies.extra({ "TRUSTED_PROXIES" => " 203.0.113.10 , 198.51.100.0/24,2001:db8::/32 " })
    assert_equal 3, extra.size
    assert extra.any? { |range| range.include?(IPAddr.new("198.51.100.77")) }
  end

  test "an invalid TRUSTED_PROXIES entry stops the boot with a clear error" do
    error = assert_raises(KilnProxies::InvalidProxy) { KilnProxies.extra({ "TRUSTED_PROXIES" => "10.0.0.1, not-an-ip" }) }
    assert_equal 'TRUSTED_PROXIES entry "not-an-ip" is not an IP address or CIDR range', error.message
  end

  test "TRUST_CLOUDFLARE_PROXIES adds Cloudflare's published IPv4 and IPv6 ranges" do
    %w[true TRUE 1 yes on].each { |value| assert KilnProxies.cloudflare?({ "TRUST_CLOUDFLARE_PROXIES" => value }), value }
    extra = KilnProxies.extra({ "TRUST_CLOUDFLARE_PROXIES" => "true" })
    assert_equal KilnProxies::CLOUDFLARE_RANGES.size, extra.size
    %w[173.245.48.1 104.16.0.1 172.64.10.10 2606:4700::1 2a06:98c0::1].each do |ip|
      assert extra.any? { |range| range.include?(IPAddr.new(ip)) }, "#{ip} should be a Cloudflare address"
    end
    %w[8.8.8.8 203.0.113.7 2001:db8::1].each do |ip|
      assert extra.none? { |range| range.include?(IPAddr.new(ip)) }, "#{ip} is not a Cloudflare address"
    end
  end
end

# Boots production in a child process and resolves request.remote_ip the way Rails does.
class ProductionClientIpTest < ActiveSupport::TestCase
  PROBE = <<~RUBY.freeze
    require File.expand_path("config/environment", Dir.pwd)
    # Runs the full middleware stack; /up is exempt from Host checks and the SSL redirect.
    ip = lambda do |remote_addr, forwarded_for, headers = {}|
      env = Rack::MockRequest.env_for("http://api.kiln.test/up", { "REMOTE_ADDR" => remote_addr,
                                      "HTTP_X_FORWARDED_FOR" => forwarded_for }.merge(headers))
      Rails.application.call(env)
      env["action_dispatch.remote_ip"].to_s
    end
    puts JSON.generate(
      via_cloudflare: ip.call("172.64.10.10", "203.0.113.7"),
      forged_via_cloudflare: ip.call("172.64.10.10", "6.6.6.6, 203.0.113.7"),
      direct_with_forged_header: ip.call("198.51.100.9", "203.0.113.7"),
      direct_with_forged_forwarded: ip.call("198.51.100.9", nil, "HTTP_FORWARDED" => "for=203.0.113.7"),
      via_cloudflare_and_private_proxy: ip.call("10.0.0.2", "203.0.113.7, 172.64.10.10")
    )
  RUBY

  def boot(extra = {})
    env = PRODUCTION_BOOT_ENV.merge("RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1", "APP_HOST" => "api.kiln.test",
                                    "CORS_ALLOWED_ORIGINS" => "https://kiln.test", "RAILS_LOG_LEVEL" => "fatal",
                                    "TURNSTILE_SECRET_KEY" => "not-a-real-secret-for-boot-test").merge(extra)
    Open3.capture3(env, RbConfig.ruby, "-e", PROBE, chdir: Rails.root.to_s)
  end

  test "behind Cloudflare the visitor's address is used and cannot be forged" do
    out, err, status = boot("TRUST_CLOUDFLARE_PROXIES" => "true")
    assert status.success?, "production boot failed: #{err.lines.first(5).join}"
    result = JSON.parse(out.lines.last)

    assert_equal "203.0.113.7", result["via_cloudflare"]
    assert_equal "203.0.113.7", result["forged_via_cloudflare"], "a forged left-hand entry must be ignored"
    assert_equal "198.51.100.9", result["direct_with_forged_header"], "requests bypassing Cloudflare keep their own address"
    assert_equal "203.0.113.7", result["via_cloudflare_and_private_proxy"]
  end

  test "without TRUST_CLOUDFLARE_PROXIES Cloudflare addresses are not trusted (previous behaviour)" do
    out, err, status = boot
    assert status.success?, "production boot failed: #{err.lines.first(5).join}"
    result = JSON.parse(out.lines.last)

    assert_equal "172.64.10.10", result["via_cloudflare"]
    assert_equal "198.51.100.9", result["direct_with_forged_header"], "a direct client must not choose its own IP"
    assert_equal "198.51.100.9", result["direct_with_forged_forwarded"], "nor through the RFC 7239 Forwarded header"
  end

  test "production refuses to boot with an invalid TRUSTED_PROXIES entry" do
    _out, err, status = boot("TRUSTED_PROXIES" => "not-an-ip")
    assert_not status.success?
    assert_includes err, 'TRUSTED_PROXIES entry "not-an-ip" is not an IP address or CIDR range'
  end
end

class DropUntrustedForwardingTest < ActiveSupport::TestCase
  def forwarded_after(remote_addr, proxies = ActionDispatch::RemoteIp::TRUSTED_PROXIES)
    seen = nil
    app = ->(env) { seen = env.slice(*KilnProxies::DropUntrustedForwarding::HEADERS); [ 200, {}, [] ] }
    env = { "REMOTE_ADDR" => remote_addr, "HTTP_FORWARDED" => "for=203.0.113.6",
            "HTTP_X_FORWARDED_FOR" => "203.0.113.7", "HTTP_CLIENT_IP" => "203.0.113.8" }
    KilnProxies::DropUntrustedForwarding.new(app, proxies).call(env)
    seen
  end

  test "keeps client IP headers from trusted proxies" do
    assert_equal 3, forwarded_after("127.0.0.1").size
    assert_equal 3, forwarded_after("10.1.2.3").size
  end

  test "removes client IP headers sent by anyone else" do
    assert_empty forwarded_after("198.51.100.9")
    assert_empty forwarded_after("not-an-ip")
    assert_empty forwarded_after(nil)
  end

  test "is part of the middleware stack, before RemoteIp" do
    stack = Rails.application.middleware.map(&:klass)
    assert_operator stack.index(KilnProxies::DropUntrustedForwarding), :<, stack.index(ActionDispatch::RemoteIp)
  end
end
