require "net/http"
require "json"

# Keeps the Approved Projects table of the "YSWS - Clanker" Airtable base the same as our database. Every project
# that was ever shipped has one row there, found by its Project ID, whatever its review came to. The other
# columns are the ones Taiyaki's Approved Projects table has, which follow the Unified YSWS template.
#
# It only goes one way: what someone types into these columns in Airtable is overwritten by the next sync.
# Other columns, and rows without a Project ID, are left alone. Rows are never deleted.
#
# Needs a personal access token with data.records:read and data.records:write on that base, as
# airtable.api_key in credentials or AIRTABLE_API_KEY in the environment. Without one, nothing syncs.
module AirtableMirror
  class Error < StandardError; end

  # By ID, so renaming the table in Airtable doesn't stop the sync.
  TABLE = URI("https://api.airtable.com/v0/appJnZLx8fbRfaf2r/tblp2TTg5modL4ESI")
  KEY = "Project ID"
  EVERY = 5.minutes
  BATCH = 10 # the most Airtable takes at once
  PAUSE = 0.25 # seconds between requests: Airtable allows 5 a second
  TEXT_MAX = 100_000 # characters in a long text field

  # Every column we fill in, from the latest ship and its maker. A new one has to be added in Airtable first.
  # Hours, justification, date and reviewer stay empty until the final check is done, so nothing gets handed in too early.
  FIELDS = {
    KEY => ->(ship) { ship.project_id },
    "Code URL" => ->(ship) { ship.repo_url },
    "Playable URL" => ->(ship) { ship.playable_url },
    "First Name" => ->(ship) { ship.user.first_name },
    "Last Name" => ->(ship) { ship.user.last_name },
    "Email" => ->(ship) { ship.user.email },
    "Screenshot" => ->(ship) { screenshot(ship.project) },
    "Description" => ->(ship) { ship.description },
    "GitHub Username" => ->(ship) { Github.repo_path(ship.repo_url)&.split("/")&.first },
    "Address (Line 1)" => ->(ship) { ship.user.address_line1 },
    "Address (Line 2)" => ->(ship) { ship.user.address_line2 },
    "City" => ->(ship) { ship.user.city },
    "State / Province" => ->(ship) { ship.user.state },
    "Country" => ->(ship) { ship.user.country },
    "ZIP / Postal Code" => ->(ship) { ship.user.postal_code },
    "Birthday" => ->(ship) { ship.user.birthdate&.iso8601 },
    "Optional - Override Hours Spent" => ->(ship) { ship.approved_hours if ship.paid? },
    "Optional - Override Hours Spent Justification" => ->(ship) { ship.full_justification if ship.paid? },
    "How did you hear about this?" => ->(ship) { ship.project.heard_from },
    "What are we doing well?" => ->(ship) { ship.project.doing_well },
    "How can we improve?" => ->(ship) { ship.project.improve },
    "Approved At" => ->(ship) { ship.reviewed_at&.to_date&.iso8601 if ship.paid? },
    "Reviewed By" => ->(ship) { ship.reviewed_by&.full_name if ship.paid? },
    "Admin Project Link" => ->(ship) { "https://clanker.hackclub.com/admin/submissions/#{ship.id}" }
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
    Project.where(id: Submission.select(:project_id)).order(:id).includes(:user, screenshot_attachment: :blob, submissions: [ :reviewed_by, :paid_by ])
  end

  # The fields to send for this project, or nil if its row is already right.
  def self.changes(project, row)
    ship = project.submissions.max_by(&:id)
    wanted = FIELDS.transform_values { |value| tidy(value.call(ship)) }
    different = wanted.reject { |name, value| same?(value, row[name]) }
    # Copies can only be fetched by Airtable from R2, not from someone's own disk.
    different.delete("Screenshot") if project.screenshot.attached? && project.screenshot.blob.service_name != "r2"
    different.merge(KEY => project.id) if different.any?
  end

  # Airtable downloads the picture and gives it an address of its own, so the name tells whether it's the same one.
  def self.screenshot(project)
    return unless project.screenshot.attached?
    blob = project.screenshot.blob
    url = blob.url(expires_in: 1.day) if blob.service_name == "r2"
    [ { "url" => url, "filename" => "screenshot-#{blob.id}#{blob.filename.extension_with_delimiter}" } ]
  end

  # The way Airtable hands values back, so they can be compared. It leaves out anything empty.
  def self.tidy(value)
    case value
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

  private_class_method :shipped, :changes, :screenshot, :tidy, :same?, :rows, :save, :request, :perform, :api_key
end
