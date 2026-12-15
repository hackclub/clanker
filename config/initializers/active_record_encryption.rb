# Derive the Active Record encryption keys from secret_key_base, so there are no extra secrets to manage.
generator = Rails.application.key_generator
derive = ->(label) { generator.generate_key("active record encryption #{label}", 32).unpack1("H*") }

ActiveRecord::Encryption.configure(
  primary_key: derive.call("primary"),
  deterministic_key: derive.call("deterministic"),
  key_derivation_salt: derive.call("salt")
)
