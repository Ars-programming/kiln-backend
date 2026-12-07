require "test_helper"

class AdminSessionTest < ActiveSupport::TestCase
  test "issue! returns a random token and stores only its digest" do
    session, token = AdminSession.issue!(admin_users(:editor), ip: "10.0.0.1", user_agent: "Minitest")
    assert token.length >= 40
    assert_equal Digest::SHA256.hexdigest(token), session.token_digest
    assert_not_equal token, session.token_digest
    assert_nil AdminSession.where(token_digest: token).first

    _, other = AdminSession.issue!(admin_users(:editor))
    assert_not_equal token, other
  end

  test "expires after the configured TTL" do
    freeze_time do
      session, = AdminSession.issue!(admin_users(:editor))
      assert_in_delta 12.hours.from_now, session.expires_at, 1.second
    end
  end

  test "TTL is configurable from the environment" do
    original = ENV["ADMIN_SESSION_TTL_HOURS"]
    ENV["ADMIN_SESSION_TTL_HOURS"] = "2"
    assert_equal 2.hours, AdminSession.ttl
  ensure
    ENV["ADMIN_SESSION_TTL_HOURS"] = original
  end

  test "find_active_by_token finds active sessions only" do
    assert_equal admin_sessions(:active), AdminSession.find_active_by_token(ACTIVE_TOKEN)
    assert_nil AdminSession.find_active_by_token(EXPIRED_TOKEN)
    assert_nil AdminSession.find_active_by_token("unknown")
    assert_nil AdminSession.find_active_by_token(nil)
  end

  test "a session stops working once it expires" do
    session, token = AdminSession.issue!(admin_users(:editor))
    travel_to(session.expires_at + 1.second) do
      assert session.expired?
      assert_nil AdminSession.find_active_by_token(token)
    end
  end

  test "expired scope" do
    assert_includes AdminSession.expired, admin_sessions(:expired)
    assert_not_includes AdminSession.expired, admin_sessions(:active)
  end

  test "revoke! removes the session" do
    admin_sessions(:active).revoke!
    assert_nil AdminSession.find_active_by_token(ACTIVE_TOKEN)
  end

  test "touch_last_used! updates at most once per minute" do
    session = admin_sessions(:active)
    session.touch_last_used!
    first = session.reload.last_used_at
    assert_not_nil first

    session.touch_last_used!
    assert_equal first, session.reload.last_used_at

    travel 2.minutes do
      session.touch_last_used!
      assert_operator session.reload.last_used_at, :>, first
    end
  end
end
