class ApplicationController < ActionController::Base
  helper_method :current_user, :phone?, :picked_plan

  private

  def current_user
    return @current_user if defined?(@current_user)
    user = User.find_by(id: session[:user_id]) if session[:user_id]
    # A login stops counting once the person's session_epoch moves past the one it was made with.
    @current_user = user if user && session[:epoch].to_i == user.session_epoch
  end

  # The AI they picked before signing up, until their first project has it.
  def picked_plan = Plan.find(session[:plan])

  # Phones and tablets that say so. Nobody can set up a code editor there.
  def phone? = request.user_agent.to_s.match?(/Mobile|Android|iPhone|iPad/)

  def log_in(user)
    reset_session
    session[:user_id] = user.id
    session[:epoch] = user.session_epoch
  end

  # Sends a PostHog event, from here because ad blockers stop a lot of what the browser sends. Someone who
  # isn't logged in yet goes by their visitor id. Analytics must never break a request, so any failure is
  # logged and ignored.
  def capture_event(event, properties = {}, user: current_user)
    properties = { device: phone? ? "phone" : "computer", app: helpers.in_app_browser }.compact.merge(properties)
    unless user # like the browser: no profile until they log in, and the same session, which ties it to their recording
      properties["$process_person_profile"] = false
      properties["$session_id"] = posthog_cookie["$sesid"][1] if posthog_cookie["$sesid"].is_a?(Array)
    end
    PostHog.capture(distinct_id: user&.posthog_distinct_id || visitor_id, event: event, properties: properties)
  rescue StandardError => error
    Rails.logger.warn("PostHog capture failed: #{error.message}")
  end

  # Where they are, going by their browser (application.js), so a day ends when theirs does.
  def their_zone = ActiveSupport::TimeZone[cookies[:tz].to_s] || Time.zone
  def their_today = Time.current.in_time_zone(their_zone).to_date

  # Who PostHog thinks this is before they log in, so both sides count the same person. Logging in joins it to
  # their account. The cookie has an account's id instead when someone was logged in here before: not theirs to use.
  def visitor_id
    session[:visitor_id] ||= posthog_cookie["distinct_id"].to_s[/\A\h{8}(-\h{4}){3}-\h{12}\z/] || SecureRandom.uuid
  end

  # What PostHog keeps in their browser. Empty with an ad blocker, and it can be nonsense, since it's theirs to edit.
  def posthog_cookie
    @posthog_cookie ||= JSON.parse(cookies["ph_#{Clanker.posthog_token}_posthog"].to_s.scrub).then { |cookie| cookie.is_a?(Hash) ? cookie : {} }
  rescue JSON::ParserError
    @posthog_cookie = {}
  end

  def require_user!
    redirect_to start_path, alert: "Log in first." unless current_user
  end

  # Admins are made from the command line: bin/rails "clanker:admin[someone@example.com]"
  def require_admin!
    raise ActionController::RoutingError, "Not Found" unless current_user&.admin?
  end

  def require_reviewer!
    raise ActionController::RoutingError, "Not Found" unless current_user&.can_review?
  end

  def new_oauth_state
    session[:oauth_state] = SecureRandom.hex(16)
  end

  def valid_oauth_state?
    expected = session.delete(:oauth_state)
    expected.present? && params[:state].present? &&
      ActiveSupport::SecurityUtils.secure_compare(expected, params[:state].to_s)
  end
end
