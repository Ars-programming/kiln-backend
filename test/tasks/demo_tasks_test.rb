require "test_helper"
require "rake"

class DemoTasksTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("demo:seed")
    %w[demo:seed demo:clear].each { |name| Rake::Task[name].reenable }
  end

  def run_task(name)
    out, _err = capture_io { Rake::Task[name].invoke }
    Rake::Task[name].reenable
    out
  end

  test "the sample data is valid, fictional and varied" do
    assert_equal 14, KilnDemo::INQUIRIES.size
    assert_equal KilnDemo::EMAILS.uniq, KilnDemo::EMAILS
    assert KilnDemo::EMAILS.all? { |email| email.end_with?(".example") }, "only reserved .example domains"
    assert_equal Inquiry::STATUSES.sort, KilnDemo::INQUIRIES.map { |i| i[:status] }.uniq.sort
    assert (KilnDemo::INQUIRIES.map { |i| i[:service] } - Inquiry::SERVICES).empty?
  end

  test "demo:seed adds every sample once, with consistent status timestamps" do
    out = nil
    assert_difference("Inquiry.count", 14) { out = run_task("demo:seed") }
    assert_includes out, "Added 14 sample inquiries (0 were already there)."

    assert_no_difference("Inquiry.count") { out = run_task("demo:seed") }
    assert_includes out, "Added 0 sample inquiries (14 were already there)."

    demo = Inquiry.where(email: KilnDemo::EMAILS)
    assert demo.where(status: "pending").all? { |i| i.read_at.nil? && i.archived_at.nil? }
    assert demo.where(status: "read").all? { |i| i.read_at.present? && i.archived_at.nil? }
    assert demo.where(status: "archived").all? { |i| i.read_at.present? && i.archived_at.present? }
    assert demo.all? { |i| i.created_at <= Time.current }
    assert demo.any? { |i| i.created_at > 1.day.ago }, "something arrived recently"
  end

  test "demo:clear removes only the samples" do
    run_task("demo:seed")
    out = nil
    assert_difference("Inquiry.count", -14) { out = run_task("demo:clear") }
    assert_includes out, "Removed 14 sample inquiries."
    assert Inquiry.exists?(inquiries(:pending_website).id), "real inquiries are kept"
  end

  test "both refuse to run in production" do
    original = Rails.env
    Rails.env = "production"
    assert_raises(KilnDemo::ProductionError) { KilnDemo.seed! }
    assert_raises(KilnDemo::ProductionError) { KilnDemo.clear! }
  ensure
    Rails.env = original
  end
end
