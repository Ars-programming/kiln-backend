module Api
  module V1
    # Public contact form endpoint.
    class InquiriesController < ApplicationController
      MAX_BODY_BYTES = 64.kilobytes
      MIN_FILL_SECONDS = 3
      # started_at comes from the visitor's clock, which may run a little fast. A time
      # further ahead than this is not a real form, so it is treated as spam.
      MAX_CLOCK_SKEW_SECONDS = 5 * 60
      PERMITTED = %i[name email phone company service budget message].freeze # turnstile_token is read separately

      json_rate_limit to: 5, within: 10.minutes, name: "inquiries-short", only: :create
      json_rate_limit to: 20, within: 1.day, name: "inquiries-daily", only: :create
      before_action :reject_large_body, only: :create

      # POST /api/v1/inquiries
      def create
        return render_received(Time.current) if spam?

        inquiry = Inquiry.new(inquiry_params)
        inquiry.ip_address = request.remote_ip.to_s.first(45)
        inquiry.user_agent = request.user_agent.to_s.first(500).presence

        # Field errors first, so a visitor fixing a typo does not have to solve the
        # challenge again; then the bot check; nothing is saved unless both pass.
        return render_validation_errors(inquiry) unless inquiry.valid?
        return unless human_verified?

        if inquiry.save
          notify_admin(inquiry)
          render_received(inquiry.created_at)
        else
          render_validation_errors(inquiry)
        end
      end

      private
        # Accept both { "name": ... } and { "inquiry": { "name": ... } }.
        def source
          nested = params[:inquiry]
          nested.is_a?(ActionController::Parameters) ? nested : params
        end

        def inquiry_params
          source.permit(*PERMITTED)
        end

        # Honeypot field filled in, no valid started_at (the website always sends it;
        # scripts that skip it are bots), a started_at too far in the future, or the form
        # was submitted implausibly fast. Bots get the same success response, but nothing
        # is stored.
        def spam?
          return true if source[:website].present? || params[:website].present?

          started_at = (source[:started_at] || params[:started_at]).to_s
          return true unless started_at.match?(/\A\d{10,16}\z/)

          elapsed = Time.current.to_f - (started_at.to_i / 1000.0)
          return true if elapsed < -MAX_CLOCK_SKEW_SECONDS

          elapsed >= 0 && elapsed < MIN_FILL_SECONDS
        end

        # Cloudflare Turnstile, when configured (always in production). Fails closed:
        # if Cloudflare cannot be reached the inquiry is rejected, not saved unchecked.
        def human_verified?
          verifier = TurnstileVerifier.from_config
          return true unless verifier.enabled?

          token = source[:turnstile_token] || params[:turnstile_token]
          result = verifier.verify(token.is_a?(String) ? token : nil, remote_ip: request.remote_ip)
          return true if result.ok?

          if result.unavailable?
            render_error("verification_unavailable", "The security check could not be completed. Please try again in a moment.",
                         status: :service_unavailable)
          else
            render_error("verification_failed", "Please complete the security check and try again.",
                         status: :unprocessable_content)
          end
          false
        end

        # Email is sent in the background. A failure to enqueue must never
        # turn a saved inquiry into an error for the visitor.
        def notify_admin(inquiry)
          InquiryMailer.new_inquiry(inquiry).deliver_later
        rescue StandardError => e
          Rails.logger.error("[Inquiries] could not enqueue admin notification for inquiry ##{inquiry.id}: #{e.class}")
        end

        def render_received(created_at)
          render_data({ status: "received", created_at: created_at }, status: :created)
        end

        def reject_large_body
          return unless request.content_length.to_i > MAX_BODY_BYTES

          render_error("payload_too_large", "The request is too large.", status: :content_too_large)
        end
    end
  end
end
