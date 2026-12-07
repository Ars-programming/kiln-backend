class Inquiry < ApplicationRecord
  SERVICES = [ "Brand identity", "Website", "Product design", "Something else" ].freeze
  STATUSES = %w[pending read archived].freeze
  MAX_LINKS = 3
  PHONE_FORMAT = /\A[0-9+\-().\s]{6,30}\z/
  LINK_PATTERN = %r{https?://|www\.}i

  enum :status, STATUSES.index_by(&:itself), default: "pending", validate: true

  # Strip surrounding whitespace and drop invisible control characters
  # (newlines and tabs are kept in the message).
  CONTROL_CHARS = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/
  normalizes :name, :phone, :company, :service, :budget,
             with: ->(v) { v.to_s.gsub(CONTROL_CHARS, "").squish.presence }
  normalizes :email, with: ->(v) { v.to_s.strip.downcase }
  normalizes :message, with: ->(v) { v.to_s.gsub(CONTROL_CHARS, "").gsub("\r\n", "\n").strip }

  validates :name, presence: true, length: { in: 2..100 }
  validates :email, presence: true, length: { maximum: 254 },
                    format: { with: URI::MailTo::EMAIL_REGEXP, message: "is not a valid email address" }
  validates :phone, format: { with: PHONE_FORMAT, message: "may contain only digits, spaces and + - ( ) ." }, allow_nil: true
  validates :company, length: { maximum: 150 }
  validates :service, inclusion: { in: SERVICES }, allow_nil: true
  validates :budget, length: { maximum: 50 }
  validates :message, presence: true, length: { in: 10..5000 }
  validates :ip_address, length: { maximum: 45 }
  validates :user_agent, length: { maximum: 500 }
  validate :limit_links_in_message

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  def self.search(query)
    term = query.to_s.strip
    return all if term.empty?

    pattern = "%#{sanitize_sql_like(term)}%"
    where("inquiries.name ILIKE :p OR inquiries.email ILIKE :p OR inquiries.company ILIKE :p OR inquiries.message ILIKE :p", p: pattern)
  end

  def mark_status!(new_status)
    new_status = new_status.to_s
    raise ArgumentError, "invalid status" unless STATUSES.include?(new_status)

    now = Time.current
    case new_status
    when "pending"
      self.read_at = nil
      self.archived_at = nil
    when "read"
      self.read_at ||= now
      self.archived_at = nil
    when "archived"
      self.archived_at = now
    end
    self.status = new_status
    save!
  end

  # Fields safe to show to an authenticated admin. Never includes the user agent.
  def admin_json
    as_json(only: %i[id name email phone company service budget message status read_at archived_at created_at updated_at])
  end

  private
    def limit_links_in_message
      return if message.blank?

      errors.add(:message, "contains too many links") if message.scan(LINK_PATTERN).size > MAX_LINKS
    end
end
