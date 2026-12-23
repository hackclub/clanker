require "net/http"
require "json"

# Ari (ari.hackclub.com) is where Hack Club reviewers look at shipped projects. We send it each
# ship, and it sends the decision back to /webhooks/ari (see AriWebhook).
# Docs: https://ari.hackclub.com/docs/webhooks
#
# Settings live in Rails credentials. Without them, reviewing happens only in /admin:
#
#   ari:
#     program_id: ...
#     signing_secret: ...   # signs what we send
#     webhook_secret: ...   # signs what Ari sends us
module Ari
  class Error < StandardError; end

  SITE = "https://webhooks.ari.hackclub.com"
  TOLERANCE = 5.minutes

  module_function

  def settings = Rails.application.credentials.ari || {}

  # Development shares its credentials with production, so it never sends: a test ship would
  # land in front of real reviewers.
  def sending? = Rails.env.production? && settings[:program_id].present? && settings[:signing_secret].present?

  # Puts a shipped project in Ari's queue. Never raises: the project stays shipped either way, and
  # a problem is saved for admins, who can send it again.
  def submit(project, thumbnail_url:)
    return unless sending?
    code, body = post("", payload(project, thumbnail_url))
    # 409 means this ship is already open there, for example when an earlier answer got lost.
    if [ 200, 202, 409 ].include?(code) && body["id"].present?
      project.update_columns(ari_id: body["id"], ari_sent_at: Time.current, ari_error: nil)
    else
      raise Error, "Ari answered #{code} #{[ body["error"], body["field"] ].compact.join(": ")}".strip
    end
  rescue Error => error
    Rails.logger.warn("Ari submit failed for project #{project.id}: #{error.message}")
    project.update_columns(ari_error: error.message)
  end

  # Takes a project off Ari's queue because an admin is deciding it here instead.
  # Raises Error if Ari might still go on to decide it.
  def withdraw(project)
    return unless sending? && (project.ari_id.present? || project.ari_error.present?)
    code, = post("/withdraw", { external_id: project.ari_external_id })
    return if code == 200
    raise Error, "Ari answered #{code}" unless code == 404
    # 404: nothing to withdraw. Fine if it's decided or was never there, but a ship waiting for its
    # second pass can't be withdrawn and gets the same answer.
    raise Error, "it's in second pass on Ari, so it has to be decided there" if phase(project) == "second_pass"
  end

  def phase(project)
    uri = URI("#{endpoint}/status?#{{ external_id: project.ari_external_id }.to_query}")
    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{settings[:signing_secret]}"
    code, body = perform(uri, request)
    return nil if code == 404
    raise Error, "Ari answered #{code}" unless code == 200
    body["phase"]
  end

  # Is this webhook really from Ari, and recent?
  def genuine?(body:, signature:, timestamp:, delivery_id:)
    secret = settings[:webhook_secret]
    return false if [ secret, signature, timestamp, delivery_id ].any?(&:blank?)
    return false unless timestamp.match?(/\A\d+\z/) && (Time.current.to_i - timestamp.to_i).abs <= TOLERANCE
    ActiveSupport::SecurityUtils.secure_compare(sign(secret, "#{timestamp}.#{delivery_id}.#{body}"), signature)
  end

  def sign(secret, text) = OpenSSL::HMAC.hexdigest("SHA256", secret, text)

  # Reviewers don't need a birthday or address, so those are never sent.
  def payload(project, thumbnail_url)
    user = project.user
    {
      external_id: project.ari_external_id,
      title: project.name,
      description: project.description,
      maker: { email: user.email, name: user.display_name, slack_id: user.slack_id, hackatime_id: user.hackatime_uid }.compact_blank,
      repo_url: project.repo_url,
      demo_url: project.playable_url,
      thumbnail_url: thumbnail_url,
      hackatime_projects: project.hackatime_projects,
      evidence: %w[commits elapsed],
      meta: { "Plan" => project.plan_info.label }
    }
  end

  def endpoint = "#{SITE}/api/ingest/#{settings[:program_id]}"

  def post(path, data)
    uri = URI("#{endpoint}#{path}")
    timestamp = Time.current.to_i.to_s
    request = Net::HTTP::Post.new(uri)
    request.body = JSON.generate(data)
    request["Content-Type"] = "application/json"
    request["X-Ari-Timestamp"] = timestamp
    request["X-Ari-Signature"] = sign(settings[:signing_secret], "#{timestamp}.#{request.body}")
    perform(uri, request)
  end

  # Returns [ status code, parsed body ].
  def perform(uri, request)
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
    body = JSON.parse(response.body.to_s) rescue {}
    [ response.code.to_i, body.is_a?(Hash) ? body : {} ]
  rescue Timeout::Error, SocketError, SystemCallError, IOError, Net::ProtocolError, OpenSSL::SSL::SSLError => error
    raise Error, "Couldn't reach Ari: #{error.class}"
  end
end
