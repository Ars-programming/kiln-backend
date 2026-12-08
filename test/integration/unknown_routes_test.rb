require "test_helper"

class UnknownRoutesTest < ActionDispatch::IntegrationTest
  test "unknown URLs return the JSON not_found envelope for every method" do
    [ [ :get, "/nope" ], [ :post, "/api/v1/nope" ], [ :put, "/api/v2/inquiries" ],
      [ :delete, "/api/v1/admin/nope" ], [ :patch, "/api/v1/inquiries/1" ], [ :get, "/index.html" ],
      [ :get, "/api/v1/admin/inquiries/1/extra" ] ].each do |verb, path|
      send(verb, path)
      assert_response :not_found, "#{verb} #{path}"
      assert_equal "application/json", response.media_type, "#{verb} #{path}"
      assert_equal({ "error" => { "code" => "not_found", "message" => "The requested resource was not found." } },
                   json, "#{verb} #{path}")
    end
  end

  test "a known path with an unsupported method is also a JSON 404" do
    get "/api/v1/inquiries"
    assert_response :not_found
    assert_equal "not_found", json["error"]["code"]
  end

  test "real routes are not shadowed by the catch-all" do
    get "/up"
    assert_response :ok

    get "/api/v1/admin/inquiries"
    assert_response :unauthorized
  end

  test "CORS preflight for an API route still works" do
    process :options, "/api/v1/inquiries", headers: {
      "Origin" => "http://localhost:3000", "Access-Control-Request-Method" => "POST"
    }
    assert_response :ok
    assert_equal "http://localhost:3000", response.headers["Access-Control-Allow-Origin"]
  end
end
