require "digest"

# Per-account limit on failed admin logins, independent of the client IP.
# After MAX_FAILURES failed attempts for one email within WINDOW, further attempts
# for that email are refused (even with the right password) until the window ends.
# The counter key is a SHA-256 of the normalised email, so addresses are never stored.
class LoginThrottle
  MAX_FAILURES = 10
  WINDOW = 15.minutes

  def initialize(email, store: RateLimited.store)
    @store = store
    @key = "admin-login-failures:#{Digest::SHA256.hexdigest(email.to_s.strip.downcase)}"
  end

  def locked?
    @store.read(@key).to_i >= MAX_FAILURES
  end

  def record_failure!
    @store.increment(@key, 1, expires_in: WINDOW)
  end

  def reset!
    @store.delete(@key)
  end
end
