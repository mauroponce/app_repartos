class LoginThrottle < ApplicationRecord
  MAX_FAILURES = 5
  WINDOW = 15.minutes

  def self.for_attempt(email:, ip:)
    create_or_find_by!(key_digest: Digest::SHA256.hexdigest("#{ip}:#{email}"))
  end

  def blocked?
    blocked_until&.future?
  end

  def register_failure!
    count = last_attempt_at && last_attempt_at > WINDOW.ago ? failed_count + 1 : 1
    update!(failed_count: count, last_attempt_at: Time.current,
      blocked_until: (WINDOW.from_now if count >= MAX_FAILURES))
  end

  def clear!
    update!(failed_count: 0, blocked_until: nil, last_attempt_at: nil)
  end
end
