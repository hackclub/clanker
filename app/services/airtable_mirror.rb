require "net/http"
require "json"

# Keeps the Projects table of the "YSWS - Clanker" Airtable base the same as our database. Every project
# that was ever shipped has one row there, found by its Project ID, whatever its review came to.
#
# It only goes one way: what someone types into these columns in Airtable is overwritten by the next sync.
# Other columns, and rows without a Project ID, are left alone. Rows are never deleted.
#
# Needs a personal access token with data.records:read and data.records:write on that base, as
# airtable.api_key in credentials or AIRTABLE_API_KEY in the environment. Without one, nothing syncs.
module AirtableMirror
  class Error < StandardError; end

  TABLE = URI("https://api.airtable.com/v0/appJnZLx8fbRfaf2r/tblV4f3mkuHOxRATC")
  KEY = "Project ID"
  EVERY = 5.minutes
  BATCH = 10 # the most Airtable takes at once
  PAUSE = 0.25 # seconds between requests: Airtable allows 5 a second
  TEXT_MAX = 100_000 # characters in a long text field

  # Who holds a review right now. It changes every few seconds and means nothing afterwards.
  PASSING = %w[claimed_by_id claimed_at claim_heartbeat_at].freeze

  # Every column we fill in, from the project and its latest ship. A new one has to be added in Airtable first.
  FIELDS = {
    KEY => ->(project, _) { project.id },
    "Name" => ->(project, _) { project.name },
    "Review Status" => ->(_, ship) { status(ship) },
    "Description" => ->(project, _) { project.description },
    "Code URL" => ->(project, _) { project.repo_url },
    "Playable URL" => ->(project, _) { project.playable_url },
    "Screenshot" => ->(project, _) { screenshot(project) },
    "Plan" => ->(project, _) { project.plan_info&.name || project.plan },
    "Plan Price" => ->(project, _) { project.plan_info&.price },

    "Maker User ID" => ->(project, _) { project.user_id },
    "Maker Slack ID" => ->(project, _) { project.user.slack_id },
    "Maker Hackatime ID" => ->(project, _) { project.user.hackatime_uid },

    "Hackatime Projects" => ->(project, _) { project.hackatime_projects.join("\n") },
    "Tracked Seconds" => ->(project, _) { project.tracked_seconds },
    "AI Seconds" => ->(project, _) { project.ai_seconds },
    "Counted Seconds" => ->(project, _) { project.counted_seconds },
    "Hours Synced At" => ->(project, _) { project.synced_at },
    "Three Hour Deal" => ->(project, _) { project.three_hour_deal },
    "Plan By Tracked Hours" => ->(project, _) { project.plan_by_tracked_hours },

    "Shipped At" => ->(project, _) { project.shipped_at },
    "Approved At" => ->(project, _) { project.approved_at },
    "Fulfilled At" => ->(project, _) { project.fulfilled_at },
    "Rejected For Good At" => ->(project, _) { project.rejected_for_good_at },
    "Project Created At" => ->(project, _) { project.created_at },
    "Project Updated At" => ->(project, _) { project.updated_at },
    "Project Reviewed By" => ->(project, _) { person(project.reviewed_by) },
    "Review Note" => ->(project, _) { project.review_note },
    "Internal Notes" => ->(project, _) { project.review_notes },

    "How did you hear about this?" => ->(project, _) { project.heard_from },
    "NPS Score" => ->(project, _) { project.nps_score },
    "What are we doing well?" => ->(project, _) { project.doing_well },
    "How can we improve?" => ->(project, _) { project.improve },

    "Ship Count" => ->(project, _) { project.submissions.size },
    "Latest Ship ID" => ->(_, ship) { ship.id },
    "Latest Ship At" => ->(_, ship) { ship.created_at },
    "Approved Hours" => ->(_, ship) { ship.approved_hours },
    "Feedback" => ->(_, ship) { ship.feedback },
    "Analysis" => ->(_, ship) { ship.analysis },
    "Checklist" => ->(_, ship) { ship.checked_items.filter_map { |item| Submission::CHECKLIST[item] }.join("\n") },
    "Reviewed By" => ->(_, ship) { person(ship.reviewed_by) },
    "Reviewed At" => ->(_, ship) { ship.reviewed_at },
    "Escalated By" => ->(_, ship) { person(ship.escalated_by) },
    "Escalated At" => ->(_, ship) { ship.escalated_at },
    "Escalation Note" => ->(_, ship) { ship.escalation_note },
    "Paid By" => ->(_, ship) { person(ship.paid_by) },
    "Paid At" => ->(_, ship) { ship.paid_at },
    "Payment Note" => ->(_, ship) { ship.payment_note },
    "Edited Justification" => ->(_, ship) { ship.justification },
    "Technical Features" => ->(_, ship) { ship.technical_features },
    "Hours Reason" => ->(_, ship) { ship.hours_reason },
    "Duplicate Reason" => ->(_, ship) { ship.duplicate_reason },
    "Age Reason" => ->(_, ship) { ship.age_reason },
    "Approved Elsewhere" => ->(_, ship) { ship.approved_elsewhere },
    "Work Dates" => ->(_, ship) { ship.work_dates.map { |name, days| "#{name}: #{Array(days).join(" to ")}" }.join("\n") },
    # Everything above about a ship is the latest one. This has them all, with who did what to each.
    "All Ships (JSON)" => ->(project, _) { JSON.pretty_generate(project.submissions.sort_by(&:id).map { |ship| history(ship) }) }
  }.freeze

  # Runs for as long as the web server does. Started from config/puma.rb.
  def self.start
    return unless Rails.env.production? # or a developer's test projects would end up in the real table
    return Rails.logger.warn("Airtable mirror is off: there's no airtable.api_key") unless api_key
    Thread.new do
      loop do
        begin
          Rails.application.executor.wrap { sync }
        rescue => error
          Rails.logger.error("Airtable mirror failed: #{error.class}: #{error.message}")
          Rails.error.report(error, handled: true)
        end
        sleep EVERY
      end
    end
  end

  # Sends whatever is different, and returns how many rows that was.
  def self.sync
    raise Error, "There's no airtable.api_key." unless api_key
    projects = shipped.to_a
    there = rows.index_by { |fields| fields[KEY] }
    changes = projects.filter_map { |project| changes(project, there[project.id] || {}) }
    changes.each_slice(BATCH) { |batch| save(batch) }
    Rails.logger.info("Airtable mirror: #{projects.size} shipped projects, #{changes.size} rows changed")
    changes.size
  end

  # Sending a project back clears its shipped_at, so having a submission is what tells.
  def self.shipped
    Project.where(id: Submission.select(:project_id)).order(:id).includes(:user, :reviewed_by,
      screenshot_attachment: :blob, submissions: [ :reviewed_by, :escalated_by, :paid_by, { events: :user } ])
  end

  # The fields to send for this project, or nil if its row is already right.
  def self.changes(project, row)
    ship = project.submissions.max_by(&:id)
    wanted = FIELDS.transform_values { |value| tidy(value.call(project, ship)) }
    different = wanted.reject { |name, value| same?(value, row[name]) }
    # Copies can only be fetched by Airtable from R2, not from someone's own disk.
    different.delete("Screenshot") if project.screenshot.attached? && project.screenshot.blob.service_name != "r2"
    different.merge(KEY => project.id) if different.any?
  end

  def self.status(ship)
    return ship.escalated? ? "Second review" : "Waiting" if ship.pending?
    return ship.paid? ? "Paid" : "Approved" if ship.approved?
    ship.project.rejected_for_good? ? "Rejected for good" : "Sent back"
  end

  # Airtable downloads the picture and gives it an address of its own, so the name tells whether it's the same one.
  def self.screenshot(project)
    return unless project.screenshot.attached?
    blob = project.screenshot.blob
    url = blob.url(expires_in: 1.day) if blob.service_name == "r2"
    [ { "url" => url, "filename" => "screenshot-#{blob.id}#{blob.filename.extension_with_delimiter}" } ]
  end

  def self.history(ship)
    ship.attributes.except("project_id", "reviewed_by_id", "escalated_by_id", "paid_by_id", *PASSING).compact.merge(
      "reviewed_by" => person(ship.reviewed_by), "escalated_by" => person(ship.escalated_by), "paid_by" => person(ship.paid_by),
      "events" => ship.events.sort_by(&:id).map { |event|
        { "action" => event.action, "by" => person(event.user), "at" => event.created_at, "details" => event.details }
      }
    )
  end

  # No full names, like on the review page.
  def self.person(user) = user && [ user.public_name, user.slack_id ].compact_blank.uniq.join(" / ")

  # The way Airtable hands values back, so they can be compared. It leaves out anything empty or unticked.
  def self.tidy(value)
    case value
    when Time, ActiveSupport::TimeWithZone then value.utc.iso8601(3)
    when BigDecimal then value.to_f
    when String then value.gsub("\r\n", "\n").strip.truncate(TEXT_MAX).presence
    else value.presence
    end
  end

  def self.same?(ours, theirs)
    return ours.pluck("filename") == theirs.pluck("filename") if ours.is_a?(Array) && theirs.is_a?(Array)
    ours == (theirs.is_a?(String) ? theirs.strip.presence : theirs.presence)
  end

  def self.rows
    found, offset = [], nil
    loop do
      page = request(Net::HTTP::Get, { pageSize: 100, offset: offset }.compact)
      found.concat(page.fetch("records").pluck("fields"))
      offset = page["offset"] or return found
    end
  end

  # Finds each row by its Project ID, or adds it. If two syncs overlap they still end up with one row.
  def self.save(batch)
    request(Net::HTTP::Patch, body: { performUpsert: { fieldsToMergeOn: [ KEY ] }, records: batch.map { |fields| { fields: fields } } })
  end

  def self.request(verb, query = {}, body: nil)
    uri = TABLE.dup
    uri.query = query.to_query.presence
    request = verb.new(uri, "Authorization" => "Bearer #{api_key}", "Content-Type" => "application/json")
    request.body = body.to_json if body
    sleep PAUSE
    response = perform(uri, request)
    return JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)
    raise Error, "Airtable answered with an error (#{response.code}): #{response.body.to_s.truncate(300)}"
  rescue JSON::ParserError
    raise Error, "Airtable sent something unreadable."
  end

  def self.perform(uri, request)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 30) { |http| http.request(request) }
  rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError
    raise Error, "Couldn't reach Airtable."
  end

  def self.api_key = Rails.application.credentials.dig(:airtable, :api_key).presence || ENV["AIRTABLE_API_KEY"].presence

  private_class_method :shipped, :changes, :status, :screenshot, :history, :person, :tidy, :same?, :rows, :save, :request, :perform, :api_key
end
