require "test_helper"

class AdminSessionsApiTest < ActionDispatch::IntegrationTest
  def login(email, password)
    post "/api/v1/admin/session", params: { email: email, password: password }.to_json,
         headers: { "Content-Type" => "application/json" }
  end

  test "login returns a token, expiry and admin profile" do
    assert_difference("AdminSession.count", 1) { login("owner@kiln.test", ADMIN_PASSWORD) }
    assert_response :created
    data = json["data"]
    assert data["token"].length >= 40
    assert data["expires_at"].present?
    assert_equal({ "id" => admin_users(:owner).id, "email" => "owner@kiln.test", "name" => "Kiln Owner", "role" => "owner" },
                 data["admin"])
    assert_not_includes response.body, "password_digest"
    assert_not AdminSession.exists?(token_digest: data["token"])

    get "/api/v1/admin/session", headers: auth_headers(data["token"])
    assert_response :ok
  end

  test "login email is case-insensitive" do
    login("  OWNER@kiln.test ", ADMIN_PASSWORD)
    assert_response :created
  end

  test "wrong password and unknown email give the same 401" do
    login("owner@kiln.test", "wrong-password-123")
    assert_response :unauthorized
    wrong_password = json

    login("ghost@kiln.test", ADMIN_PASSWORD)
    assert_response :unauthorized
    assert_equal wrong_password, json
    assert_equal "invalid_credentials", json["error"]["code"]
  end

  test "missing credentials give 401" do
    post "/api/v1/admin/session", params: "{}", headers: { "Content-Type" => "application/json" }
    assert_response :unauthorized
  end

  test "login is rate limited to 5 attempts per minute" do
    5.times do
      login("owner@kiln.test", "wrong-password-123")
      assert_response :unauthorized
    end
    login("owner@kiln.test", ADMIN_PASSWORD)
    assert_response :too_many_requests
    assert_equal "rate_limited", json["error"]["code"]
    assert_equal "60", response.headers["Retry-After"]
  end

  test "session verification returns the current admin" do
    get "/api/v1/admin/session", headers: auth_headers
    assert_response :ok
    assert_equal "owner@kiln.test", json["data"]["admin"]["email"]
    assert json["data"]["expires_at"].present?
  end

  test "logout revokes the token" do
    assert_difference("AdminSession.count", -1) { delete "/api/v1/admin/session", headers: auth_headers }
    assert_response :no_content

    get "/api/v1/admin/session", headers: auth_headers
    assert_response :unauthorized
  end

  test "expired token is rejected" do
    get "/api/v1/admin/session", headers: auth_headers(EXPIRED_TOKEN)
    assert_response :unauthorized
    assert_equal "unauthorized", json["error"]["code"]
  end

  test "token stops working after it expires" do
    travel_to(admin_sessions(:active).expires_at + 1.minute) do
      get "/api/v1/admin/session", headers: auth_headers
      assert_response :unauthorized
    end
  end
end
