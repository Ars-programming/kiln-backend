require "test_helper"
require "rake"

class AdminTasksTest < ActiveSupport::TestCase
  NEW_PASSWORD = "a-brand-new-password-42".freeze

  # Interactive terminal double: records whether echo was turned off while reading.
  class FakeTerminal < StringIO
    attr_reader :noecho_reads

    def tty? = true

    def noecho
      @noecho_reads = (@noecho_reads || 0) + 1
      yield self
    end
  end

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("admin:reset_password")
    %w[admin:reset_password admin:revoke_sessions].each { |name| Rake::Task[name].reenable }
    @owner = admin_users(:owner)
    @editor = admin_users(:editor)
    @editor.admin_sessions.create!(token_digest: Digest::SHA256.hexdigest("editor-token"), expires_at: 1.hour.from_now)
  end

  def run_task(name, arg, stdin: "")
    original_stdin = $stdin
    $stdin = stdin.is_a?(String) ? StringIO.new(stdin) : stdin
    out, err = capture_io do
      Rake::Task[name].invoke(*arg)
    rescue SystemExit => e
      @exit_status = e.status
    end
    [ out, err ]
  ensure
    $stdin = original_stdin
    Rake::Task[name].reenable
  end

  test "reset_password asks twice, updates the password and revokes only that admin's sessions" do
    @exit_status = nil
    out, _err = run_task("admin:reset_password", "OWNER@kiln.test ", stdin: "#{NEW_PASSWORD}\n#{NEW_PASSWORD}\n")

    assert_nil @exit_status
    assert_includes out, "New password for owner@kiln.test"
    assert_includes out, "Repeat the new password"
    assert_equal 1, out.scan("typing cannot be hidden").size, "piped input gets one visibility warning"
    assert_includes out, "Password updated for owner@kiln.test. Revoked 2 session(s)."
    assert_not_includes out, NEW_PASSWORD
    assert @owner.reload.authenticate(NEW_PASSWORD)
    assert_not @owner.authenticate(ADMIN_PASSWORD)
    assert_equal 0, @owner.admin_sessions.count
    assert_equal 1, @editor.admin_sessions.count
  end

  test "reset_password turns echo off on an interactive terminal" do
    terminal = FakeTerminal.new("#{NEW_PASSWORD}\n#{NEW_PASSWORD}\n")
    out, _err = run_task("admin:reset_password", "owner@kiln.test", stdin: terminal)

    assert_equal 2, terminal.noecho_reads
    assert_not_includes out, NEW_PASSWORD
    assert_not_includes out, "typing cannot be hidden"
    assert @owner.reload.authenticate(NEW_PASSWORD)
  end

  test "reset_password also clears the account's failed-login lockout" do
    throttle = LoginThrottle.new(@owner.email)
    LoginThrottle::MAX_FAILURES.times { throttle.record_failure! }
    assert throttle.locked?

    run_task("admin:reset_password", "owner@kiln.test", stdin: "#{NEW_PASSWORD}\n#{NEW_PASSWORD}\n")
    assert_not throttle.locked?
  end

  test "reset_password changes nothing when the passwords differ, are too short, or input ends" do
    [ "#{NEW_PASSWORD}\nsomething-else-entirely\n", "short-pass1\nshort-pass1\n", "#{NEW_PASSWORD}\n", "" ].each do |stdin|
      @exit_status = nil
      _out, err = run_task("admin:reset_password", "owner@kiln.test", stdin: stdin)

      assert_equal 1, @exit_status, "stdin: #{stdin.inspect}"
      assert_match(/do not match|too short|No password entered/, err)
      assert_not_includes err, NEW_PASSWORD
      assert @owner.reload.authenticate(ADMIN_PASSWORD), "password changed for stdin: #{stdin.inspect}"
      assert_equal 2, @owner.admin_sessions.count
    end
  end

  test "reset_password requires an existing admin email" do
    [ nil, "", "nobody@kiln.test" ].each do |email|
      @exit_status = nil
      _out, err = run_task("admin:reset_password", email, stdin: "#{NEW_PASSWORD}\n#{NEW_PASSWORD}\n")
      assert_equal 1, @exit_status
      assert_match(/Give the admin's email|No admin account/, err)
    end
    assert @owner.reload.authenticate(ADMIN_PASSWORD)
  end

  test "revoke_sessions logs out one admin" do
    out, _err = run_task("admin:revoke_sessions", "owner@kiln.test")
    assert_includes out, "Revoked 2 session(s)."
    assert_equal 0, @owner.admin_sessions.count
    assert_equal 1, @editor.admin_sessions.count
  end

  test "revoke_sessions[all] logs out every admin" do
    out, _err = run_task("admin:revoke_sessions", "all")
    assert_includes out, "Revoked 3 session(s)."
    assert_equal 0, AdminSession.count
  end

  test "revoke_sessions requires an email or all" do
    @exit_status = nil
    _out, err = run_task("admin:revoke_sessions", nil)
    assert_equal 1, @exit_status
    assert_match(/Give the admin's email/, err)
    assert_equal 3, AdminSession.count
  end
end
