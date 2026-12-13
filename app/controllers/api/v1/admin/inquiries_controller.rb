module Api
  module V1
    module Admin
      class InquiriesController < BaseController
        DEFAULT_PER_PAGE = 20
        MAX_PER_PAGE = 100
        MAX_PAGE = 10_000 # same limit as the admin website; keeps OFFSET queries bounded
        STATUS_FILTERS = (Inquiry::STATUSES + %w[all]).freeze

        # GET /api/v1/admin/inquiries?q=&status=&page=&per_page=
        # Archived inquiries are hidden unless status=archived or status=all.
        def index
          status = params[:status].presence
          if status && !STATUS_FILTERS.include?(status)
            return render_error("validation_failed", "Invalid status filter.", status: :unprocessable_content,
                                details: { status: [ "must be one of: #{STATUS_FILTERS.join(', ')}" ] })
          end

          scope = Inquiry.search(params[:q])
          scope = case status
          when nil then scope.where.not(status: "archived")
          when "all" then scope
          else scope.where(status: status)
          end

          page = params[:page].to_i.clamp(1, MAX_PAGE)
          per_page = params[:per_page].present? ? params[:per_page].to_i.clamp(1, MAX_PER_PAGE) : DEFAULT_PER_PAGE
          total = scope.count
          records = scope.newest_first.offset((page - 1) * per_page).limit(per_page)

          render_data(records.map(&:admin_json),
                      meta: { page: page, per_page: per_page, total_count: total,
                              total_pages: (total.to_f / per_page).ceil })
        end

        # GET /api/v1/admin/inquiries/:id
        def show
          render_data(Inquiry.find(params[:id]).admin_json)
        end

        # PATCH /api/v1/admin/inquiries/:id   { "status": "read" }
        def update
          inquiry = Inquiry.find(params[:id])
          status = (params[:status] || params.dig(:inquiry, :status)).to_s

          unless Inquiry::STATUSES.include?(status)
            return render_error("validation_failed", "Invalid status.", status: :unprocessable_content,
                                details: { status: [ "must be one of: #{Inquiry::STATUSES.join(', ')}" ] })
          end

          inquiry.mark_status!(status)
          render_data(inquiry.admin_json)
        end

        # DELETE /api/v1/admin/inquiries/:id   Permanent; archiving is the reversible option.
        def destroy
          inquiry = Inquiry.find(params[:id])
          inquiry.destroy!
          # Audit line without personal data: which admin removed which record.
          Rails.logger.info("[admin] admin_user_id=#{current_admin.id} deleted inquiry_id=#{inquiry.id}")
          head :no_content
        end
      end
    end
  end
end
