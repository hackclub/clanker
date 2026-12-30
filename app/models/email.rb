# Every email typed in to sign up, whether or not they went on to log in. Never deleted.
class Email < ApplicationRecord
  encrypts :address, deterministic: true # so it can still be looked up

  def self.remember(address) = create_or_find_by!(address: address)

  # The ones nobody has an account with, newest first. Someone who logged in with a different email is still in here.
  def self.without_account
    known = User.where.not(email: nil).pluck(:email).to_set(&:downcase)
    order(created_at: :desc).reject { |email| known.include?(email.address) }
  end
end
