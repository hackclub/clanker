# How Claude reads the review queue and hands in its reviews. Those only fill in the draft on the review page:
# nothing here can approve, send back or pay for a project, so a leaked key can't either.
#
# Every request needs "Authorization: Bearer <key>", with the key from review_api.key in credentials or
# REVIEW_API_KEY in the environment. Without a key of at least 32 characters the whole API is a 404.
class Api::SubmissionsController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods
  include ActiveStorage::SetCurrent

  KEY_MIN = 32

  rate_limit to: 120, within: 1.minute, with: -> { problem("Too many requests.", :too_many_requests) }
  before_action :require_key!
  rescue_from Submission::Refused, with: ->(error) { problem(error.message, :unprocessable_entity) }
  rescue_from ActiveRecord::RecordNotFound, with: -> { problem("There's no such submission.", :not_found) }

  # What Claude hasn't looked at yet, longest wait first.
  def index
    waiting = Submission.queue.where(claude_reviewed_at: nil).order(:created_at).limit(100)
    render json: { submissions: waiting.map { |ship| { id: ship.id, name: ship.name, shipped_at: ship.created_at.iso8601 } } }
  end

  def show
    ship = Submission.find(params[:id])
    if ship.pending?
      ship.measure_hackatime!
      ship.find_duplicates!
    end
    render json: { submission: details(ship) }
  end

  def review
    ship = Submission.find(params[:id])
    ship.take_claude_review!(params.permit(:outcome, *Submission::CLAUDE_TEXTS.keys).to_h)
    render json: { ok: true, url: admin_submission_url(ship) }
  end

  private

  def require_key!
    key = Rails.application.credentials.dig(:review_api, :key).presence || ENV["REVIEW_API_KEY"].to_s
    return problem("Not found.", :not_found) if key.length < KEY_MIN
    known = authenticate_with_http_token { |given, _| ActiveSupport::SecurityUtils.secure_compare(given, key) }
    problem("Wrong key.", :unauthorized) unless known
  end

  def problem(message, status) = render(json: { error: message }, status: status)

  # What's needed to judge the project. Nothing that says who made it: no name, email, birthday or address.
  def details(ship)
    screenshot = ship.project.screenshot
    {
      id: ship.id, status: ship.status, in_second_review: ship.escalated?, shipped_at: ship.created_at.iso8601,
      name: ship.name, description: ship.description, repo_url: ship.repo_url, playable_url: ship.playable_url,
      screenshot_url: (screenshot.url(expires_in: 1.hour) if screenshot.attached?),
      plan: ship.plan_info.name, hours_needed: ship.hours_needed.to_f, tracked_hours: ship.tracked_hours.to_f,
      ai_hours: (ship.ai_hours.to_f if ship.ai_seconds), counted_hours: ship.counted_hours.to_f,
      hackatime_projects: ship.hackatime_projects, work_dates: ship.work_dates,
      approved_elsewhere: ship.approved_elsewhere.presence, duplicates_checked: ship.duplicates_checked?, over_age: ship.over_age?,
      earlier_ships: ship.project.submissions.where(id: ...ship.id).order(:id).map { |old| { status: old.status, feedback: old.feedback, shipped_at: old.created_at.iso8601 } }
    }
  end
end
