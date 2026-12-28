require "net/http"
require "json"

# Sends every approved project to Telescreen, where Hack Club's Fraud Squad checks its hours and Hackatime
# time, and copies back what they found. Nothing can be paid before that. Once an admin has done the final
# check, Telescreen is told how it ended. Works like Taiyaki's (https://github.com/hackclub/taiyaki, MIT).
#
# Needs the API key of Clanker's event in Telescreen, as telescreen.api_key in credentials or
# TELESCREEN_API_KEY in the environment. Without one this is all off, and payments don't wait for it.
module Telescreen
  class Error < StandardError; end
  # We can't reach it, or it won't talk to us at all. Everything is tried again at the next sync.
  class Down < Error; end
  # It answered, but doesn't want this one project.
  class Refused < Error
    attr_reader :code

    def initialize(code, message)
      @code = code
      super(message)
    end
  end

  API = "https://telescreen.hackclub.com/api/v1/ysws"
  VERSION = "2026-12-29" # of the API's behaviour, sent with every request
  EVERY = 5.minutes
  RETRY_AFTER = 1.hour # for a project it refused
  RESULTS = %w[pass pass_with_deduction fraud could_not_review].freeze
  DEDUCTION = "deflateHours" # the number field the Fraud Squad fills in with the hours to take off
  MAX_HACKATIME_PROJECTS = 50
  MAX_REASON = 2000
  NO_RESULT = { telescreen_result: nil, telescreen_note: nil, telescreen_deduction: nil, telescreen_reviewed_at: nil }.freeze

  def self.on? = api_key.present?

  # Runs for as long as the web server does. Started from config/puma.rb.
  def self.start
    return unless Rails.env.production? # or a developer's test projects would end up with the Fraud Squad
    return Rails.logger.warn("Telescreen is off: there's no telescreen.api_key") unless on?
    Thread.new do
      loop do
        begin
          Rails.application.executor.wrap { sync }
        rescue => error
          Rails.logger.error("Telescreen sync failed: #{error.class}: #{error.message}")
          Rails.error.report(error, handled: true)
        end
        sleep EVERY
      end
    end
  end

  def self.sync
    raise Error, "There's no telescreen.api_key." unless on?
    unsent.find_each { |ship| attempt(ship) { send_ship(ship) } }
    Submission.unpaid.where.not(telescreen_id: nil).find_each { |ship| attempt(ship) { read_result(ship) } }
    finished.find_each { |ship| attempt(ship) { report_outcome(ship) } }
  end

  # Approved, but not there yet.
  def self.unsent
    Submission.unpaid.where(telescreen_id: nil)
      .where("telescreen_failed_at IS NULL OR telescreen_failed_at < ?", RETRY_AFTER.ago).includes(project: :user)
  end

  # Paid or sent back here, and Telescreen doesn't know yet.
  def self.finished
    Submission.where.not(telescreen_id: nil).where(telescreen_outcome: nil)
      .merge(Submission.paid.or(Submission.rejected))
  end

  # Trouble with one project must not hold up the others. Only if Telescreen is down is there no point going on.
  def self.attempt(ship)
    yield
  rescue Refused => error
    Rails.logger.warn("Telescreen refused submission #{ship.id} (#{error.code}): #{error.message}")
    ship.update_columns(telescreen_error: error.message, telescreen_failed_at: Time.current)
  rescue Down
    raise
  rescue => error
    Rails.logger.error("Telescreen sync failed for submission #{ship.id}: #{error.class}: #{error.message}")
    Rails.error.report(error, handled: true)
  end

  # The external ID makes this safe to repeat: Telescreen answers with the project it already has.
  def self.send_ship(ship)
    id = request(Net::HTTP::Post, "/projects", payload(ship))["id"].presence or raise Error, "Telescreen took submission #{ship.id} but gave no ID."
    ship.with_lock do
      next if ship.telescreen_id
      ship.update!(telescreen_id: id, telescreen_error: nil, telescreen_failed_at: nil)
      ship.log "telescreen_sent", nil
    end
  end

  # Only what the check needs: no names, emails, birthdays or addresses.
  def self.payload(ship)
    maker = ship.user
    {
      externalId: "submission-#{ship.id}",
      name: ship.name,
      kind: "hackatime",
      codeUrl: ship.repo_url,
      demoUrl: ship.playable_url.presence,
      submitter: { slackId: maker.slack_id.presence, hackatimeId: maker.hackatime_uid.to_s[/\A\d+\z/] }.compact,
      hackatimeProjects: ship.hackatime_projects.first(MAX_HACKATIME_PROJECTS),
      window: { start: Clanker::START_DATE.beginning_of_day.utc.iso8601, end: ship.created_at.utc.iso8601 }
    }.compact
  end

  # Read again until it's paid, because the Fraud Squad can change its mind.
  def self.read_result(ship)
    found = find(ship.telescreen_id)
    ship.with_lock do
      next unless ship.unpaid?
      if found.nil? # deleted there. Send it again, unless we already have what we need.
        ship.update!(telescreen_id: nil, telescreen_state: nil) unless ship.telescreen_result
        next
      end
      state, review = found.values_at("state", "review")
      ship.assign_attributes(telescreen_state: state, telescreen_error: nil, telescreen_failed_at: nil)
      if (result = result_of(found))
        ship.assign_attributes(telescreen_result: result, telescreen_note: review["note"].presence,
          telescreen_deduction: deduction(review), telescreen_reviewed_at: review["at"])
        news = "telescreen_result" if ship.telescreen_result_changed? || ship.telescreen_deduction_changed?
      elsif ship.telescreen_result # taken back, or no longer something we understand, so it can't be paid on
        ship.assign_attributes(NO_RESULT)
        news = "telescreen_reopened"
      end
      ship.save!
      ship.log(news, nil, result: ship.telescreen_result, deduction: ship.telescreen_deduction&.to_s("F")) if news
    end
  end

  # nil while there's nothing to act on. A result we don't know is neither a pass nor fraud, and fraud only
  # counts once it's final.
  def self.result_of(found)
    result = found.dig("review", "result")
    return unless RESULTS.include?(result)
    found["state"] == "decided" || (found["state"] == "awaiting_review" && result != "fraud") ? result : nil
  end

  # Anything that isn't a number of hours takes nothing off.
  def self.deduction(review)
    hours = BigDecimal(review.dig("fields", DEDUCTION).to_s, exception: false)
    hours.round(2) if hours&.finite? && hours.positive? && hours < 10_000
  end

  # Telescreen only takes an outcome after its own review, and often approves a pass by itself.
  def self.report_outcome(ship)
    found = find(ship.telescreen_id)
    if found.nil? || %w[decided withdrawn].include?(found["state"])
      ship.update_columns(telescreen_outcome: found&.dig("outcome", "status") || found&.fetch("state") || "deleted")
    elsif result_of(found)
      outcome = ship.paid? ? { status: "approved" } : { status: "rejected", reason: ship.feedback.to_s.truncate(MAX_REASON) }
      request(Net::HTTP::Post, "/projects/#{ERB::Util.url_encode(ship.telescreen_id)}/outcome", outcome)
      ship.update_columns(telescreen_outcome: outcome[:status])
    end
  end

  def self.find(id)
    request(Net::HTTP::Get, "/projects/#{ERB::Util.url_encode(id)}").fetch("project")
  rescue Refused => error
    raise unless error.code == 404
  end

  def self.request(verb, path, body = nil)
    uri = URI("#{API}#{path}")
    request = verb.new(uri, "Authorization" => "Bearer #{api_key}", "Robert-Version" => VERSION, "Content-Type" => "application/json")
    request.body = body.to_json if body
    response = perform(uri, request)
    code = response.code.to_i
    return JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)
    message = message_in(response.body)
    # A bad key or too many requests isn't about this project.
    raise Down, "Telescreen won't talk to us (#{code}): #{message}" if [ 401, 403, 429 ].include?(code)
    raise Refused.new(code, message) if code.between?(400, 499)
    raise Error, "Telescreen answered with an error (#{code}): #{message}"
  rescue JSON::ParserError
    raise Error, "Telescreen sent something unreadable."
  end

  def self.message_in(body)
    parsed = JSON.parse(body.to_s)
    (parsed.is_a?(Hash) && parsed["message"].presence || body).to_s.truncate(300)
  rescue JSON::ParserError
    body.to_s.truncate(300)
  end

  def self.perform(uri, request)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 20) { |http| http.request(request) }
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError
    raise Down, "Couldn't reach Telescreen."
  end

  def self.api_key = Rails.application.credentials.dig(:telescreen, :api_key).presence || ENV["TELESCREEN_API_KEY"].presence

  private_class_method :unsent, :finished, :attempt, :send_ship, :payload, :read_result, :result_of, :deduction,
    :report_outcome, :find, :request, :message_in, :perform, :api_key
end
