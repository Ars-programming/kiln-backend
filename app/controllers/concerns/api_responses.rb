# Consistent JSON envelopes:
#   success: { "data": ..., "meta": { ... } }       (meta only when given)
#   error:   { "error": { "code": "...", "message": "...", "details": { ... } } }
module ApiResponses
  extend ActiveSupport::Concern

  included do
    rescue_from StandardError, with: :render_internal_error unless Rails.env.local?
    rescue_from ActiveRecord::RecordNotFound, with: :render_not_found
    rescue_from ActionController::ParameterMissing, with: :render_bad_request
    rescue_from ActionDispatch::Http::Parameters::ParseError, with: :render_bad_request
    rescue_from ActiveRecord::RecordInvalid, with: :render_record_invalid
  end

  private
    def render_data(data, status: :ok, meta: nil)
      body = { data: data }
      body[:meta] = meta if meta
      render json: body, status: status
    end

    def render_error(code, message, status:, details: nil)
      error = { code: code, message: message }
      error[:details] = details if details.present?
      render json: { error: error }, status: status
    end

    def render_validation_errors(record)
      render_error("validation_failed", "Some fields are invalid.",
                   status: :unprocessable_content, details: record.errors.to_hash(true))
    end

    def render_record_invalid(exception)
      render_validation_errors(exception.record)
    end

    def render_not_found(_exception = nil)
      render_error("not_found", "The requested resource was not found.", status: :not_found)
    end

    def render_bad_request(_exception = nil)
      render_error("bad_request", "The request could not be understood.", status: :bad_request)
    end

    # Logs only the exception class, request id and the app line that raised it:
    # exception messages can contain user data (SQL values, emails, tokens).
    def render_internal_error(exception)
      app_dir = "#{Rails.root}/app/"
      location = exception.backtrace&.find { |line| line.start_with?(app_dir) }
      location = location&.delete_prefix("#{Rails.root}/")&.split(":in ")&.first
      details = [ "request_id=#{request.request_id}", ("at #{location}" if location) ].compact.join(" ")
      Rails.logger.error("Unhandled #{exception.class} (#{details})")
      render_error("internal_error", "Something went wrong. Please try again later.", status: :internal_server_error)
    end
end
