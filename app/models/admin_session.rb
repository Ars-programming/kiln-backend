require "digest"

class AdminSession < ApplicationRecord
  TOUCH_INTERVAL = 1.minute

  belongs_to :admin_user

  validates :token_digest, presence: true, uniqueness: true
  validates :expires_at, presence: true
  validates :ip_address, length: { maximum: 45 }
  validates :user_agent, length: { maximum: 500 }

  scope :active, -> { where("expires_at > ?", Time.current) }
  scope :expired, -> { where("expires_at <= ?", Time.current) }

  class << self
    def ttl
      hours = ENV.fetch("ADMIN_SESSION_TTL_HOURS", "12").to_i
      (hours.positive? ? hours : 12).hours
    end

    def digest(token)
      Digest::SHA256.hexdigest(token.to_s)
    end

    # Creates a session and returns [session, plain_token]. The plain token is
    # never stored; only its SHA-256 digest is persisted.
    def issue!(admin_user, ip: nil, user_agent: nil)
      token = SecureRandom.urlsafe_base64(32)
      session = create!(
        admin_user: admin_user,
        token_digest: digest(token),
        expires_at: Time.current + ttl,
        ip_address: ip.to_s.first(45).presence,
        user_agent: user_agent.to_s.first(500).presence
      )
      [ session, token ]
    end

    def find_active_by_token(token)
      return nil if token.blank? || token.length > 200

      active.includes(:admin_user).find_by(token_digest: digest(token))
    end
  end

  def expired?
    expires_at <= Time.current
  end

  def touch_last_used!
    return if last_used_at && last_used_at > TOUCH_INTERVAL.ago

    update_column(:last_used_at, Time.current)
  end

  def revoke!
    destroy!
  end
end
