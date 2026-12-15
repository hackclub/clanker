# What the pages are allowed to load and run. Scripts need to come from us or Plausible,
# and inline scripts need this request's nonce.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    policy.script_src :self, "https://plausible.io"
    policy.connect_src :self, "https://plausible.io"
    policy.img_src :self, :data, :https            # screenshots are served from R2
    policy.style_src :self, :unsafe_inline         # the pages use style attributes
    policy.object_src :none
    policy.base_uri :self
    policy.frame_ancestors :none
    policy.form_action :self, "https://auth.hackclub.com", "https://hackatime.hackclub.com"
  end

  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]
end
