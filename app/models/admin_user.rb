class AdminUser < ApplicationRecord
  ROLES = %w[admin owner].freeze
  MIN_PASSWORD_LENGTH = 12

  has_secure_password
  has_many :admin_sessions, dependent: :delete_all

  enum :role, ROLES.index_by(&:itself), default: "admin", validate: true

  normalizes :email, with: ->(v) { v.to_s.strip.downcase }
  normalizes :name, with: ->(v) { v.to_s.squish }

  validates :email, presence: true, length: { maximum: 254 },
                    format: { with: URI::MailTo::EMAIL_REGEXP },
                    uniqueness: { case_sensitive: false }
  validates :name, presence: true, length: { maximum: 100 }
  # has_secure_password already enforces presence on create and the 72-byte bcrypt limit.
  validates :password, length: { minimum: MIN_PASSWORD_LENGTH }, allow_nil: true

  def as_json(_options = nil)
    { "id" => id, "email" => email, "name" => name, "role" => role }
  end
end
