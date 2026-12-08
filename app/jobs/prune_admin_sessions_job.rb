# Deletes expired admin sessions (login tokens). Scheduled daily in production by
# config/recurring.yml; also available as `bin/rails admin:prune_sessions`.
class PruneAdminSessionsJob < ApplicationJob
  queue_as :default

  def perform
    count = AdminSession.expired.delete_all
    Rails.logger.info("Pruned #{count} expired admin session(s)")
    count
  end
end
