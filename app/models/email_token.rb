# An email address, encrypted so it can go in a link. Instagram's browser and the phone's real one don't share a session,
# and a plain address would end up in people's history and in PostHog.
module EmailToken
  def self.write(email) = (encryptor.encrypt_and_sign(email, expires_in: 1.hour, purpose: :login) if email.present?)

  # nil if it's missing, made up or too old.
  def self.read(token)
    encryptor.decrypt_and_verify(token.to_s, purpose: :login) if token.present?
  rescue ActiveSupport::MessageEncryptor::InvalidMessage
    nil
  end

  def self.encryptor
    key = Rails.application.key_generator.generate_key("email token", ActiveSupport::MessageEncryptor.key_len)
    ActiveSupport::MessageEncryptor.new(key, url_safe: true)
  end
  private_class_method :encryptor
end
