# PostHog configuration. The posthog-rails gem wires the integration into Rails
# (middleware, Rails.error subscriber, ActiveJob hooks, shutdown). This file
# chooses which features are active and creates the single client when configured.

PostHog::Rails.configure do |config|
  # Capture unhandled controller exceptions and Rails.error reports
  config.auto_capture_exceptions = true

  # Also capture exceptions Rails rescues and renders as error pages
  config.report_rescued_exceptions = true

  # Capture ActiveJob failures and carry the request identity into jobs
  config.auto_instrument_active_job = true

  # Attach the signed-in user to captured exceptions (the defaults, shown for visibility)
  config.capture_user_context = true
  config.current_user_method = :current_user
  config.user_id_method = :posthog_distinct_id
end

# Leave the SDK uninitialized without a token (always, outside production), so everything is a safe no-op.
if (token = Clanker.posthog_token)
  PostHog.init do |config|
    config.api_key = token
    config.host = ENV["POSTHOG_HOST"].presence || "https://us.i.posthog.com"
    config.on_error = proc { |status, msg| Rails.logger.error("PostHog error (#{status}): #{msg}") }
  end
elsif Rails.env.production?
  Rails.logger.warn("POSTHOG_PROJECT_TOKEN is missing, so nothing is sent to PostHog.")
end
