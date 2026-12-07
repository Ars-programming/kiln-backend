# Wrapper around Rails 8's built-in `rate_limit` that renders the standard
# JSON error with a Retry-After header. The counter store comes from
# config.x.rate_limit_store (an in-process MemoryStore in development/test,
# Rails.cache / Solid Cache in production so limits are shared across processes).
module RateLimited
  extend ActiveSupport::Concern

  def self.store
    Rails.application.config.x.rate_limit_store || Rails.cache
  end

  class_methods do
    def json_rate_limit(to:, within:, name:, by: -> { request.remote_ip }, **options)
      rate_limit(to: to, within: within, by: by, name: name, store: RateLimited.store,
                 with: -> { render_rate_limited(within) }, **options)
    end
  end

  private
    def render_rate_limited(within)
      response.set_header("Retry-After", within.to_i.to_s)
      render_error("rate_limited", "Too many requests. Please try again later.", status: :too_many_requests)
    end
end
