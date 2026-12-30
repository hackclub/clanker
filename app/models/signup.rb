# Someone who typed in their email but hasn't logged in yet, so we can remind them to finish. Not kept for long:
# logging in deletes it (the account has the email then), and so does a week without trying again.
class Signup < ApplicationRecord
  KEEP = 7.days

  encrypts :email, deterministic: true # so it can still be looked up

  def self.remember(email, plan: nil)
    forget_old
    signup = create_or_find_by!(email: email)
    signup.update!(plan: plan || signup.plan, updated_at: Time.current)
  end

  def self.finished(*emails)
    where(email: emails.compact_blank.map(&:downcase)).delete_all
    forget_old
  end

  # There's nothing here that runs on a schedule, so this happens whenever someone signs up or logs in.
  def self.forget_old = where(updated_at: ..KEEP.ago).delete_all
end
