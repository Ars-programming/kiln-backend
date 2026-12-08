require "test_helper"
require "rake"
require "fugit"

class PruneAdminSessionsJobTest < ActiveJob::TestCase
  test "deletes only expired sessions and returns the count" do
    assert_difference -> { AdminSession.count }, -1 do
      assert_equal 1, PruneAdminSessionsJob.perform_now
    end
    assert AdminSession.exists?(admin_sessions(:active).id)
    assert_not AdminSession.exists?(ActiveRecord::FixtureSet.identify(:expired))
  end

  test "a session expiring later is pruned once it has expired" do
    travel 7.hours do
      assert_equal 2, PruneAdminSessionsJob.perform_now
    end
    assert_equal 0, AdminSession.count
  end

  test "admin:prune_sessions uses the job" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("admin:prune_sessions")
    Rake::Task["admin:prune_sessions"].reenable
    assert_output(/Deleted 1 expired admin session\(s\)/) { Rake::Task["admin:prune_sessions"].invoke }
    assert_equal [ admin_sessions(:active).id ], AdminSession.pluck(:id)
  end

  test "production recurring schedule runs the job daily at 03:30 app time" do
    config = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml"))
    task = config.fetch("production").fetch("prune_expired_admin_sessions")

    assert_equal PruneAdminSessionsJob, task.fetch("class").constantize
    schedule = Fugit.parse(task.fetch("schedule"), multi: :fail)
    assert_instance_of Fugit::Cron, schedule, "Solid Queue only accepts single cron schedules"
    assert_equal "30 3 * * *", schedule.to_cron_s
  end
end
