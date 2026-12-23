# The two services people connect. Client IDs and secrets live in Rails credentials:
#
#   hack_club_auth:
#     client_id: ...
#     client_secret: ...
#   hackatime:
#     client_id: ...
#     client_secret: ...
module Providers
  def self.hack_club
    OauthClient.new(
      site: "https://auth.hackclub.com",
      client_id: credentials.dig(:hack_club_auth, :client_id),
      client_secret: credentials.dig(:hack_club_auth, :client_secret),
      scope: "openid email name slack_id verification_status basic_info address")
  end

  # The person's identity from Hack Club Auth: name, email, birthday, addresses, eligibility.
  def self.hack_club_identity(token)
    hack_club.get("/api/v1/me", token).fetch("identity")
  end

  # Hack Club Auth's "portal" pages: the person does one thing there (prove their age, add an
  # address) and is sent straight back to return_to. That URL's host has to be one of this app's
  # registered redirect URIs.
  def self.hack_club_verify_url(return_to) = "https://auth.hackclub.com/portal/verify?#{{ return_to: }.to_query}"
  def self.hack_club_address_url(return_to) = "https://auth.hackclub.com/portal/address?#{{ return_to: }.to_query}"

  def self.hackatime
    OauthClient.new(
      site: "https://hackatime.hackclub.com",
      client_id: credentials.dig(:hackatime, :client_id),
      client_secret: credentials.dig(:hackatime, :client_secret),
      scope: "profile read")
  end

  def self.credentials = Rails.application.credentials

  # Time per Hackatime project since the program started:
  # { totals: { "project name" => seconds }, trust_level: "blue" | "yellow" | "red" | "green" }
  def self.hackatime_stats(user)
    query = { features: "projects", start_date: Clanker::START_DATE.iso8601 }.to_query
    data = hackatime.get("/api/v1/users/my/stats?#{query}", user.hackatime_token)
    projects = data.dig("data", "projects") || []
    {
      totals: projects.to_h { |project| [ project["name"], project["total_seconds"].to_i ] },
      trust_level: data.dig("trust_factor", "trust_level")
    }
  end

  # What Hackatime counts as AI or not really building. Same list as Taiyaki.
  AI_CATEGORIES = [ "ai coding", "browsing", "meeting", "communicating" ].freeze

  # How a submission's time splits, up to the moment it shipped: { total: seconds, ai: seconds }.
  # Overlapping projects are counted twice here, so only the ratio is comparable to the tracked hours.
  def self.hackatime_split(submission)
    user = submission.user
    # Hackatime only filters by category properly with exactly these parameters, a %20 for every
    # space, plain commas, and an end date with a numeric UTC offset.
    base = { total_seconds: "true", filter_by_project: submission.hackatime_projects,
             start_date: Clanker::START_DATE.iso8601, end_date: submission.created_at.getlocal("-12:00").iso8601 }
    total, ai = [ base, base.merge(filter_by_category: AI_CATEGORIES) ].map do |params|
      query = params.map { |key, value| "#{key}=#{Array(value).map { |v| ERB::Util.url_encode(v) }.join(",")}" }.join("&")
      hackatime.get("/api/v1/users/#{ERB::Util.url_encode(user.hackatime_uid)}/stats?#{query}", user.hackatime_token)
        .fetch("total_seconds") { raise OauthClient::Error, "No total in Hackatime's answer" }.to_i
    end
    { total: total, ai: [ ai, total ].min }
  end
end
