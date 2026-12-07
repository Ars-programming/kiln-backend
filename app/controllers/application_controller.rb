class ApplicationController < ActionController::API
  include ApiResponses
  include RateLimited
end
