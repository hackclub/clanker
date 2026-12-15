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
end
