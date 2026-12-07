module Api
  module V1
    module Admin
      # Every admin endpoint inherits Bearer-token authentication from here.
      class BaseController < ApplicationController
        json_rate_limit to: 300, within: 5.minutes, name: "admin",
                        by: -> { bearer_token.present? ? AdminSession.digest(bearer_token) : request.remote_ip }
        before_action :authenticate_admin!

        private
          attr_reader :current_admin_session

          def current_admin
            current_admin_session&.admin_user
          end

          def authenticate_admin!
            @current_admin_session = AdminSession.find_active_by_token(bearer_token)
            if @current_admin_session
              @current_admin_session.touch_last_used!
            else
              render_error("unauthorized", "Authentication required.", status: :unauthorized)
            end
          end

          def bearer_token
            header = request.authorization.to_s
            header.start_with?("Bearer ") ? header.delete_prefix("Bearer ").strip.presence : nil
          end
      end
    end
  end
end
