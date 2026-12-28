# An admin letting Claude use the MCP server as them. Starts as a short-lived code, which is traded once for an access
# token and a refresh token. Stops working when the person is logged out everywhere or is no longer an admin.
class McpGrant < ApplicationRecord
  CODE_LASTS = 5.minutes
  ACCESS_LASTS = 1.hour
  REFRESH_LASTS = 30.days # since it was last used
  RETRY_LASTS = 1.minute

  belongs_to :user

  def self.digest(secret) = Digest::SHA256.hexdigest(secret.to_s)

  # The code to send back to Claude.
  def self.start!(user:, client_id:, redirect_uri:, code_challenge:)
    where(updated_at: ...REFRESH_LASTS.ago).or(where(access_digest: nil, created_at: ...CODE_LASTS.ago)).delete_all
    code = SecureRandom.urlsafe_base64(32)
    create!(user: user, session_epoch: user.session_epoch, client_id: digest(client_id), redirect_uri: redirect_uri, code_challenge: code_challenge, code_digest: digest(code))
    code
  end

  # The admin an access token belongs to, or nil.
  def self.user_for(token)
    grant = find_by(access_digest: digest(token)) if token.present?
    grant.user if grant&.good? && grant.access_expires_at.future?
  end

  # Both of these give the new tokens, or nil if they're refused.
  def self.trade_code(code:, client_id:, redirect_uri:, code_verifier:)
    grant = find_by(code_digest: digest(code)) or return
    grant.with_lock do
      # Using a code twice means someone else has it, so nobody keeps access.
      next grant.destroy! && nil if grant.access_digest
      challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(code_verifier.to_s), padding: false)
      next unless grant.good? && grant.created_at > CODE_LASTS.ago && grant.client_id == digest(client_id) &&
        grant.redirect_uri == redirect_uri && ActiveSupport::SecurityUtils.secure_compare(grant.code_challenge, challenge)
      grant.new_tokens!
    end
  rescue ActiveRecord::RecordNotFound
    nil # someone else just used it up
  end

  def self.refresh(token:, client_id:)
    return if token.blank?
    grant = find_by(refresh_digest: digest(token)) || find_by(old_refresh_digest: digest(token)) or return
    grant.with_lock do
      next unless grant.client_id == digest(client_id)
      # The same goes for an old refresh token, unless Claude just asked twice at once.
      next (grant.destroy! if grant.refreshed_at < RETRY_LASTS.ago) && nil if grant.refresh_digest != digest(token)
      next unless grant.good? && grant.refreshed_at > REFRESH_LASTS.ago
      grant.new_tokens!
    end
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def good? = user.admin? && session_epoch == user.session_epoch

  def new_tokens!
    access, refresh = Array.new(2) { SecureRandom.urlsafe_base64(32) }
    update!(access_digest: self.class.digest(access), access_expires_at: ACCESS_LASTS.from_now,
      old_refresh_digest: refresh_digest, refresh_digest: self.class.digest(refresh), refreshed_at: Time.current)
    { access_token: access, token_type: "Bearer", expires_in: ACCESS_LASTS.to_i, refresh_token: refresh }
  end
end
