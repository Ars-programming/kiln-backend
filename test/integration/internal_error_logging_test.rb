require "test_helper"

class InternalErrorLoggingTest < ActionDispatch::IntegrationTest
  SECRET = "Key (email)=(private.person@example.com) token=abc123secret".freeze

  # Throwaway controller: the StandardError handler is only installed outside
  # development/test, so it is added here explicitly.
  class ExplodingController < ApplicationController
    rescue_from StandardError, with: :render_internal_error

    def show
      error = RuntimeError.new(SECRET)
      error.set_backtrace([ "#{Rails.root}/app/models/inquiry.rb:12:in 'Inquiry#save'", "/gems/lib/x.rb:1:in 'call'" ])
      raise error
    end

    def outside_app
      raise ArgumentError, SECRET
    end
  end

  def capture_log
    io = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    with_routing do |routes|
      routes.draw do
        get "/boom", to: "internal_error_logging_test/exploding#show"
        get "/boom2", to: "internal_error_logging_test/exploding#outside_app"
      end
      yield
    end
    io.string
  ensure
    Rails.logger = original
  end

  test "500s log the class, request id and app location, never the message" do
    log = capture_log do
      get "/boom", headers: { "X-Request-Id" => "req-test-123" }
      assert_response :internal_server_error
      assert_equal({ "error" => { "code" => "internal_error", "message" => "Something went wrong. Please try again later." } }, json)
      assert_not_includes response.body, "private.person"
    end

    assert_includes log, "Unhandled RuntimeError (request_id=req-test-123 at app/models/inquiry.rb:12)"
    assert_not_includes log, "private.person@example.com"
    assert_not_includes log, "abc123secret"
  end

  test "errors raised outside app/ log class and request id only" do
    log = capture_log do
      get "/boom2", headers: { "X-Request-Id" => "req-test-456" }
      assert_response :internal_server_error
    end

    assert_includes log, "Unhandled ArgumentError (request_id=req-test-456)"
    assert_not_includes log, "private.person@example.com"
  end
end
