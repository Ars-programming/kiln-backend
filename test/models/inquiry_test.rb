require "test_helper"

class InquiryTest < ActiveSupport::TestCase
  def build(attrs = {})
    Inquiry.new({ name: "Jane Doe", email: "jane@example.com", message: "Please build us a website." }.merge(attrs))
  end

  test "valid with required fields only" do
    inquiry = build
    assert inquiry.valid?, inquiry.errors.full_messages.inspect
    assert_equal "pending", inquiry.status
  end

  test "requires name, email and message" do
    inquiry = Inquiry.new
    assert_not inquiry.valid?
    %i[name email message].each { |f| assert inquiry.errors[f].any?, "expected error on #{f}" }
  end

  test "rejects invalid email addresses" do
    [ "plainaddress", "missing@", "@nouser.com", "a b@example.com" ].each do |email|
      assert_not build(email: email).valid?, "#{email} should be invalid"
    end
  end

  test "normalizes email and whitespace" do
    inquiry = build(email: "  Jane@Example.COM ", name: "  Jane   Doe ", company: "   ")
    assert_equal "jane@example.com", inquiry.email
    assert_equal "Jane Doe", inquiry.name
    assert_nil inquiry.company
  end

  test "strips control characters" do
    inquiry = build(name: "Jane\u0000 Doe", message: "Hello\u0007 there,\r\nsecond line")
    assert_equal "Jane Doe", inquiry.name
    assert_equal "Hello there,\nsecond line", inquiry.message
  end

  test "enforces length limits" do
    assert_not build(name: "J").valid?
    assert_not build(name: "J" * 101).valid?
    assert_not build(message: "too short").valid?
    assert_not build(message: "x" * 5001).valid?
    assert_not build(company: "c" * 151).valid?
    assert_not build(budget: "b" * 51).valid?
  end

  test "service must be one of the frontend project types" do
    assert build(service: "Website").valid?
    assert_not build(service: "Hacking").valid?
  end

  test "phone format" do
    assert build(phone: "+1 (555) 010-2030").valid?
    assert_not build(phone: "call me maybe").valid?
    assert_not build(phone: "123").valid?
  end

  test "rejects messages with too many links" do
    assert build(message: "See https://a.com and https://b.com and www.c.com").valid?
    assert_not build(message: "http://a.com http://b.com http://c.com www.d.com").valid?
  end

  test "status must be a known value" do
    inquiry = build
    inquiry.status = "deleted"
    assert_not inquiry.valid?
  end

  test "mark_status! sets read and archived timestamps" do
    inquiry = inquiries(:pending_website)
    inquiry.mark_status!("read")
    assert inquiry.read?
    assert_not_nil inquiry.read_at

    inquiry.mark_status!("archived")
    assert inquiry.archived?
    assert_not_nil inquiry.archived_at

    inquiry.mark_status!("pending")
    assert inquiry.pending?
    assert_nil inquiry.read_at
    assert_nil inquiry.archived_at

    assert_raises(ArgumentError) { inquiry.mark_status!("bogus") }
  end

  test "search matches name, email, company and message and escapes wildcards" do
    assert_includes Inquiry.search("analytical"), inquiries(:pending_website)
    assert_includes Inquiry.search("GRACE@"), inquiries(:read_branding)
    assert_includes Inquiry.search("refresh"), inquiries(:read_branding)
    assert_empty Inquiry.search("%")
    assert_equal Inquiry.count, Inquiry.search("  ").count
  end

  test "admin_json never includes ip address or user agent" do
    json = inquiries(:pending_website).admin_json
    assert_not json.key?("ip_address")
    assert_not json.key?("user_agent")
    assert_equal "ada@example.com", json["email"]
  end
end
