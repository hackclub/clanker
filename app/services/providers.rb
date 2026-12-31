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

  # Time per Hackatime project since the program started, up to until_time if given:
  # { totals: { "project name" => seconds }, trust_level: "blue" | "yellow" | "red" | "green" }
  def self.hackatime_stats(user, until_time: nil)
    query = { features: "projects", start_date: Clanker::START_DATE.iso8601, end_date: until_time&.utc&.iso8601 }.compact.to_query
    data = hackatime.get("/api/v1/users/my/stats?#{query}", user.hackatime_token)
    projects = data.dig("data", "projects") || []
    {
      totals: projects.to_h { |project| [ project["name"], project["total_seconds"].to_i ] },
      trust_level: data.dig("trust_factor", "trust_level")
    }
  end

  # Seconds of "ai coding" in these Hackatime projects. nil if it can't be measured: Hackatime splits the
  # list at commas, so it can't look up a project with a comma in its name.
  def self.hackatime_ai_seconds(user, names, until_time: Time.current)
    return 0 if names.empty?
    return nil if names.any? { |name| name.include?(",") }
    # Hackatime only filters properly with a %20 for every space, plain commas, and a numeric UTC offset.
    query = { total_seconds: "true", filter_by_project: names, filter_by_category: "ai coding",
              start_date: Clanker::START_DATE.iso8601, end_date: until_time.getlocal("-12:00").iso8601 }
      .map { |key, value| "#{key}=#{Array(value).map { |v| ERB::Util.url_encode(v) }.join(",")}" }.join("&")
    hackatime.get("/api/v1/users/my/stats?#{query}", user.hackatime_token)
      .fetch("total_seconds") { raise OauthClient::Error, "No total in Hackatime's answer" }.to_i
  end

  # Seconds worked per day on these Hackatime projects, in the given time zone: { "2026-12-30" => 5400 }.
  def self.hackatime_days(user, names, zone:)
    names.each_with_object(Hash.new(0)) do |name, days|
      query = { project: name, start_date: Clanker::START_DATE.iso8601 }.to_query
      spans = hackatime.get("/api/v1/users/my/heartbeats/spans?#{query}", user.hackatime_token)["spans"] || []
      spans.each do |span|
        from, to = span.values_at("start_time", "end_time").map { |time| zone.at(time) }
        while from < to # split at midnight
          stop = [ from.tomorrow.beginning_of_day, to ].min
          days[from.to_date.iso8601] += (stop - from).round
          from = stop
        end
      end
    end
  end

  # The first and last day someone worked on a Hackatime project, as [ "2026-12-14", "2026-12-20" ], or nil.
  def self.hackatime_work_dates(user, name, until_time:)
    query = { project: name, start_date: Clanker::START_DATE.iso8601, end_date: until_time.utc.iso8601 }.to_query
    spans = hackatime.get("/api/v1/users/my/heartbeats/spans?#{query}", user.hackatime_token)["spans"].presence or return
    [ spans.map { |span| span["start_time"] }.min, spans.map { |span| span["end_time"] }.max ].map { |time| Time.zone.at(time).to_date.iso8601 }
  end
end
