module Api
  module V1
    module Admin
      class SessionsController < BaseController
        skip_before_action :authenticate_admin!, only: :create
        json_rate_limit to: 5, within: 1.minute, name: "admin-login", only: :create

        # POST /api/v1/admin/session   { "email": "...", "password": "..." }
        def create
          email = params[:email].to_s
          throttle = LoginThrottle.new(email)
          return render_account_throttled if throttle.locked?

          # authenticate_by is timing-safe: it still runs a bcrypt comparison
          # when the email is unknown, so both failures look the same.
          admin = AdminUser.authenticate_by(email: email, password: params[:password].to_s)
          unless admin
            throttle.record_failure!
            return render_error("invalid_credentials", "Invalid email or password.", status: :unauthorized)
          end

          throttle.reset!

          session, token = AdminSession.issue!(admin, ip: request.remote_ip, user_agent: request.user_agent)
          render_data({ token: token, expires_at: session.expires_at, admin: admin.as_json }, status: :created)
        end

        # GET /api/v1/admin/session
        def show
          render_data({ expires_at: current_admin_session.expires_at, admin: current_admin.as_json })
        end

        # DELETE /api/v1/admin/session
        def destroy
          current_admin_session.revoke!
          head :no_content
        end

        private
          # Same response for known and unknown emails, so it reveals nothing about accounts.
          def render_account_throttled
            response.set_header("Retry-After", LoginThrottle::WINDOW.to_i.to_s)
            render_error("rate_limited", "Too many failed login attempts. Please wait 15 minutes and try again.",
                         status: :too_many_requests)
          end
      end
    end
  end
end
