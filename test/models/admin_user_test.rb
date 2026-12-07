require "test_helper"

class AdminUserTest < ActiveSupport::TestCase
  def build(attrs = {})
    AdminUser.new({ email: "new@kiln.test", name: "New Admin", password: "a-long-enough-password" }.merge(attrs))
  end

  test "valid admin with default role" do
    admin = build
    assert admin.valid?, admin.errors.full_messages.inspect
    assert_equal "admin", admin.role
  end

  test "requires email, name and password" do
    admin = AdminUser.new
    assert_not admin.valid?
    %i[email name password].each { |f| assert admin.errors[f].any?, "expected error on #{f}" }
  end

  test "email must be valid and unique case-insensitively" do
    assert_not build(email: "not-an-email").valid?
    duplicate = build(email: "  OWNER@kiln.TEST ")
    assert_equal "owner@kiln.test", duplicate.email
    assert_not duplicate.valid?
    assert duplicate.errors[:email].any?
  end

  test "database also enforces case-insensitive uniqueness" do
    assert_raises(ActiveRecord::RecordNotUnique) do
      AdminUser.insert_all!([ { email: "OWNER@KILN.TEST", name: "x", password_digest: "x", role: "admin",
                                created_at: Time.current, updated_at: Time.current } ])
    end
  end

  test "password minimum length" do
    assert_not build(password: "short").valid?
    assert_not build(password: "x" * 11).valid?
    assert build(password: "x" * 12).valid?
  end

  test "password longer than 72 bytes is rejected" do
    assert_not build(password: "x" * 73).valid?
  end

  test "stores only a bcrypt digest and authenticates" do
    admin = build
    admin.save!
    assert admin.password_digest.start_with?("$2")
    assert_not_includes admin.password_digest, "a-long-enough-password"
    assert admin.authenticate("a-long-enough-password")
    assert_not admin.authenticate("wrong-password-123")
  end

  test "authenticate_by works with mixed-case email" do
    assert_equal admin_users(:owner), AdminUser.authenticate_by(email: "Owner@Kiln.test", password: ADMIN_PASSWORD)
    assert_nil AdminUser.authenticate_by(email: "owner@kiln.test", password: "nope-nope-nope")
    assert_nil AdminUser.authenticate_by(email: "ghost@kiln.test", password: ADMIN_PASSWORD)
  end

  test "role must be admin or owner" do
    admin = build
    admin.role = "superuser"
    assert_not admin.valid?
  end

  test "as_json exposes no password digest" do
    json = admin_users(:owner).as_json
    assert_equal %w[email id name role], json.keys.sort
  end

  test "deleting an admin deletes its sessions" do
    assert_difference("AdminSession.count", -2) { admin_users(:owner).destroy }
  end
end
