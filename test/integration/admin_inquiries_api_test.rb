require "test_helper"

class AdminInquiriesApiTest < ActionDispatch::IntegrationTest
  PROTECTED = [
    [ :get, "/api/v1/admin/session" ],
    [ :delete, "/api/v1/admin/session" ],
    [ :get, "/api/v1/admin/inquiries" ],
    [ :patch, "/api/v1/admin/inquiries/1" ]
  ].freeze

  test "every admin route requires a valid token" do
    [ {}, auth_headers("bogus-token"), auth_headers(EXPIRED_TOKEN), { "Authorization" => "Basic abc" } ].each do |headers|
      PROTECTED.each do |verb, path|
        send(verb, path, headers: headers)
        assert_response :unauthorized, "#{verb} #{path} with #{headers.keys.inspect}"
        assert_equal "unauthorized", json["error"]["code"]
      end
    end
  end

  test "lists non-archived inquiries newest first with pagination meta" do
    get "/api/v1/admin/inquiries", headers: auth_headers
    assert_response :ok
    emails = json["data"].map { |i| i["email"] }
    assert_equal %w[grace@example.com ada@example.com], emails
    assert_equal({ "page" => 1, "per_page" => 20, "total_count" => 2, "total_pages" => 1 }, json["meta"])
    assert_not json["data"].first.key?("ip_address")
    assert_not json["data"].first.key?("user_agent")
  end

  test "filters by status" do
    get "/api/v1/admin/inquiries", params: { status: "archived" }, headers: auth_headers
    assert_equal %w[alan@example.com], json["data"].map { |i| i["email"] }

    get "/api/v1/admin/inquiries", params: { status: "all" }, headers: auth_headers
    assert_equal 3, json["meta"]["total_count"]

    get "/api/v1/admin/inquiries", params: { status: "pending" }, headers: auth_headers
    assert_equal %w[ada@example.com], json["data"].map { |i| i["email"] }
  end

  test "invalid status filter returns 422" do
    get "/api/v1/admin/inquiries", params: { status: "deleted" }, headers: auth_headers
    assert_response :unprocessable_content
    assert_equal "validation_failed", json["error"]["code"]
  end

  test "searches" do
    get "/api/v1/admin/inquiries", params: { q: "brand identity" }, headers: auth_headers
    assert_equal %w[grace@example.com], json["data"].map { |i| i["email"] }
  end

  test "paginates and clamps per_page" do
    get "/api/v1/admin/inquiries", params: { status: "all", per_page: 2, page: 2 }, headers: auth_headers
    assert_equal({ "page" => 2, "per_page" => 2, "total_count" => 3, "total_pages" => 2 }, json["meta"])
    assert_equal %w[alan@example.com], json["data"].map { |i| i["email"] }

    get "/api/v1/admin/inquiries", params: { per_page: 1000, page: -3 }, headers: auth_headers
    assert_equal 100, json["meta"]["per_page"]
    assert_equal 1, json["meta"]["page"]
  end

  test "updates status" do
    inquiry = inquiries(:pending_website)
    patch "/api/v1/admin/inquiries/#{inquiry.id}", params: { status: "read" }.to_json,
          headers: auth_headers.merge("Content-Type" => "application/json")
    assert_response :ok
    assert_equal "read", json["data"]["status"]
    assert json["data"]["read_at"].present?
    assert inquiry.reload.read?

    patch "/api/v1/admin/inquiries/#{inquiry.id}", params: { status: "archived" }.to_json,
          headers: auth_headers.merge("Content-Type" => "application/json")
    assert_equal "archived", json["data"]["status"]
    assert json["data"]["archived_at"].present?
  end

  test "rejects invalid status updates" do
    inquiry = inquiries(:pending_website)
    patch "/api/v1/admin/inquiries/#{inquiry.id}", params: { status: "deleted" }.to_json,
          headers: auth_headers.merge("Content-Type" => "application/json")
    assert_response :unprocessable_content
    assert_equal "validation_failed", json["error"]["code"]
    assert inquiry.reload.pending?
  end

  test "unknown inquiry returns 404" do
    patch "/api/v1/admin/inquiries/0", params: { status: "read" }.to_json,
          headers: auth_headers.merge("Content-Type" => "application/json")
    assert_response :not_found
    assert_equal "not_found", json["error"]["code"]
  end
end
