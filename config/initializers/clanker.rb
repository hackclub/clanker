# Program settings.
module Clanker
  # Only Hackatime time logged on or after this date counts.
  START_DATE = Date.new(2026, 12, 14)
  # Hack Club programs are for people 18 and under.
  MIN_AGE = 13
  MAX_AGE = 18
  # The last day to ship something new. It counts until that day is over everywhere on Earth (UTC-12).
  DEADLINE = Date.new(2027, 1, 15)
  def self.closed? = days_left.negative?
  def self.days_left = (DEADLINE - Time.now.getlocal("-12:00").to_date).to_i

  # Only production sends anything to PostHog. People are identified there by their ID in the database, so a user
  # on someone's own machine would overwrite the real person with the same ID.
  def self.posthog_token = (ENV["POSTHOG_PROJECT_TOKEN"]&.strip.presence if Rails.env.production?)

  # Hack Club's rule: time Hackatime calls "ai coding" counts for at most a third.
  def self.counted_seconds(total, ai) = total - ai + ai / 3
end

# Production refuses to boot with anything missing, so a half-configured deploy fails at
# startup instead of on someone's first login or upload. (Skipped while Docker builds assets.)
if Rails.env.production? && ENV["SECRET_KEY_BASE_DUMMY"].blank?
  credentials = Rails.application.credentials
  needed = {
    "hack_club_auth.client_id" => credentials.dig(:hack_club_auth, :client_id),
    "hack_club_auth.client_secret" => credentials.dig(:hack_club_auth, :client_secret),
    "hackatime.client_id" => credentials.dig(:hackatime, :client_id),
    "hackatime.client_secret" => credentials.dig(:hackatime, :client_secret),
    "r2.access_key_id" => credentials.dig(:r2, :access_key_id),
    "r2.secret_access_key" => credentials.dig(:r2, :secret_access_key),
    "r2.endpoint" => credentials.dig(:r2, :endpoint),
    "r2.bucket" => credentials.dig(:r2, :bucket),
    "DATABASE_URL (environment variable)" => ENV["DATABASE_URL"]
  }
  missing = needed.select { |_, value| value.blank? }.keys
  abort "Clanker can't start. Missing: #{missing.join(', ')}. Everything but DATABASE_URL lives in Rails credentials." if missing.any?
end
