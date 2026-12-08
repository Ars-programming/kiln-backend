# Target of the catch-all route: unknown URLs get the standard JSON 404 envelope
# instead of Rails' routing error page.
class ErrorsController < ApplicationController
  def not_found
    render_not_found
  end
end
