# What the pages are allowed to load and run. Scripts need to come from us or Plausible,
# and inline scripts need this request's nonce.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    # PostHog: script-src for the lazy-loaded SDK bundles, connect-src for event ingestion and
    # the project config on the assets host (session replay won't start without it),
    # worker-src blob: for session replay's worker.
    posthog_host = ENV["POSTHOG_HOST"].presence || "https://us.i.posthog.com"
    posthog_assets_host = posthog_host.sub(".i.posthog.com", "-assets.i.posthog.com")
    policy.script_src :self, "https://plausible.io", "https://*.posthog.com"
    policy.connect_src :self, "https://plausible.io", posthog_host, posthog_assets_host
    policy.worker_src :self, :blob
    policy.img_src :self, :data, :https            # screenshots are served from R2
    policy.media_src :self, :https                 # screen recordings too
    policy.style_src :self, :unsafe_inline         # the pages use style attributes
    policy.frame_src "https://www.youtube-nocookie.com" # the Hackatime setup video
    policy.object_src :none
    policy.base_uri :self
    policy.frame_ancestors :none
    policy.form_action :self, "https://auth.hackclub.com", "https://hackatime.hackclub.com"
  end

  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]
end
