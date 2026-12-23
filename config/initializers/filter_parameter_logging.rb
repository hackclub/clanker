# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :code, :state, :note, :survey, :heard_from, :doing_well, :improve, :description, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  # People's details in Ari's webhooks
  :maker, :authors, :reviewer, :collaborators, :edited_by, :justification, :fraud
]
