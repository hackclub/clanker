# Everyone who typed in their email to sign up, so we can remind the ones who never logged in. Kept for good:
# logging in only marks it finished.
class Signup < ApplicationRecord
  encrypts :email, deterministic: true # so it can still be looked up

  scope :unfinished, -> { where(finished_at: nil) }

  def self.remember(email, plan: nil)
    signup = create_or_find_by!(email: email)
    signup.update!(plan: plan || signup.plan, updated_at: Time.current)
  end

  # Takes the email they typed and the one on their account, which can differ.
  def self.finish(*emails) = unfinished.where(email: emails.compact_blank.map(&:downcase)).update_all(finished_at: Time.current)
end
