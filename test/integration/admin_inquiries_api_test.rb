require "test_helper"

class AdminInquiriesApiTest < ActionDispatch::IntegrationTest
  PROTECTED = [
    [ :get, "/api/v1/admin/session" ],
    [ :delete, "/api/v1/admin/session" ],
    [ :get, "/api/v1/admin/inquiries" ],
    [ :patch, "/api/v1/admin/inquiries/1" ],
    [ :get, "/api/v1/admin/inquiries/1" ],
    [ :delete, "/api/v1/admin/inquiries/1" ],
    [ :get, "/api/v1/admin/stats" ]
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

    get "/api/v1/admin/inquiries", params: { page: 1_000_000_000 }, headers: auth_headers
    assert_response :ok
    assert_equal 10_000, json["meta"]["page"]
    assert_equal [], json["data"]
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

  test "shows a single inquiry including archived ones" do
    inquiry = inquiries(:archived_product)
    get "/api/v1/admin/inquiries/#{inquiry.id}", headers: auth_headers
    assert_response :ok
    assert_equal inquiry.id, json["data"]["id"]
    assert_equal "archived", json["data"]["status"]
    assert_equal inquiry.message, json["data"]["message"]
    assert_not json["data"].key?("ip_address")
    assert_not json["data"].key?("user_agent")
  end

  test "show returns 404 for an unknown inquiry" do
    get "/api/v1/admin/inquiries/0", headers: auth_headers
    assert_response :not_found
    assert_equal "not_found", json["error"]["code"]
  end

  test "stats summarise inquiries by status and recency" do
    fresh = Inquiry.create!(name: "Today Visitor", email: "today@example.com", message: "Created today for the stats test.")
    get "/api/v1/admin/stats", headers: auth_headers
    assert_response :ok
    data = json["data"]
    assert_equal 4, data["total"]
    assert_equal 2, data["pending"]
    assert_equal 1, data["read"]
    assert_equal 1, data["archived"]
    assert_equal 1, data["today"]
    assert_equal 4, data["last_7_days"]

    latest_ids = data["latest"].map { |i| i["id"] }
    assert_equal [ fresh.id, inquiries(:read_branding).id, inquiries(:pending_website).id ], latest_ids
    assert_not_includes latest_ids, inquiries(:archived_product).id
    assert_not data["latest"].first.key?("user_agent")
  end

  test "stats latest is limited to five" do
    6.times { |n| Inquiry.create!(name: "Visitor #{n}", email: "v#{n}@example.com", message: "Message number #{n} for limit test.") }
    get "/api/v1/admin/stats", headers: auth_headers
    assert_equal 5, json["data"]["latest"].size
  end

  test "stats today follows the configured time zone's day boundary (Asia/Yerevan, UTC+4)" do
    stats = -> { get("/api/v1/admin/stats", headers: auth_headers) && json["data"] }

    # 2026-12-08 00:30 in Yerevan = 2026-12-07 20:30 UTC; the Yerevan day began at 20:00 UTC.
    travel_to Time.utc(2026, 12, 7, 20, 30) do
      # Baselines from fixtures only, so fixture timestamps cannot affect the result.
      before_yerevan = Time.use_zone("Asia/Yerevan") { stats.call }
      before_utc = Time.use_zone("UTC") { stats.call }

      [ Time.utc(2026, 12, 7, 19, 59, 59),   # 23:59:59 Yerevan, previous day: not today
        Time.utc(2026, 12, 7, 20, 0, 0),     # 00:00:00 Yerevan: today
        Time.utc(2026, 12, 7, 20, 0, 1) ]    # 00:00:01 Yerevan: today
        .each_with_index do |at, n|
          Inquiry.create!(name: "Boundary #{n}", email: "boundary#{n}@example.com",
                          message: "Time zone boundary inquiry #{n}.", created_at: at)
        end

      yerevan = Time.use_zone("Asia/Yerevan") { stats.call }
      assert_equal 2, yerevan["today"] - before_yerevan["today"]
      assert_equal 3, yerevan["last_7_days"] - before_yerevan["last_7_days"]

      # Under UTC all three fall on 2026-12-07, so the zone changes the result.
      utc = Time.use_zone("UTC") { stats.call }
      assert_equal 3, utc["today"] - before_utc["today"]
    end
  end

  test "deletes an inquiry permanently" do
    inquiry = inquiries(:read_branding)
    assert_difference("Inquiry.count", -1) do
      delete "/api/v1/admin/inquiries/#{inquiry.id}", headers: auth_headers
    end
    assert_response :no_content
    assert_empty response.body
    assert_not Inquiry.exists?(inquiry.id)

    get "/api/v1/admin/inquiries/#{inquiry.id}", headers: auth_headers
    assert_response :not_found
  end

  test "deleting an unknown inquiry returns 404 and deletes nothing" do
    assert_no_difference("Inquiry.count") { delete "/api/v1/admin/inquiries/0", headers: auth_headers }
    assert_response :not_found
    assert_equal "not_found", json["error"]["code"]
  end

  test "deleting without a valid token deletes nothing" do
    assert_no_difference("Inquiry.count") do
      delete "/api/v1/admin/inquiries/#{inquiries(:pending_website).id}", headers: auth_headers(EXPIRED_TOKEN)
    end
    assert_response :unauthorized
  end

  test "unknown inquiry returns 404" do
    patch "/api/v1/admin/inquiries/0", params: { status: "read" }.to_json,
          headers: auth_headers.merge("Content-Type" => "application/json")
    assert_response :not_found
    assert_equal "not_found", json["error"]["code"]
  end
end
