module Api
  module V1
    module Admin
      # Summary numbers for the dashboard overview.
      class StatsController < BaseController
        LATEST_LIMIT = 5

        # GET /api/v1/admin/stats
        def show
          counts = Inquiry.group(:status).count
          latest = Inquiry.where.not(status: "archived").newest_first.limit(LATEST_LIMIT)

          render_data({
            total: counts.values.sum,
            pending: counts.fetch("pending", 0),
            read: counts.fetch("read", 0),
            archived: counts.fetch("archived", 0),
            today: Inquiry.where(created_at: Time.zone.now.beginning_of_day..).count,
            last_7_days: Inquiry.where(created_at: 7.days.ago..).count,
            latest: latest.map(&:admin_json)
          })
        end
      end
    end
  end
end
