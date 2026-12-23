class ApplicationController < ActionController::Base
  helper_method :current_user

  private

  def current_user
    return @current_user if defined?(@current_user)
    user = User.find_by(id: session[:user_id]) if session[:user_id]
    # A login stops counting once the person's session_epoch moves past the one it was made with.
    @current_user = user if user && session[:epoch].to_i == user.session_epoch
  end

  def log_in(user)
    reset_session
    session[:user_id] = user.id
    session[:epoch] = user.session_epoch
  end

  # Sends a PostHog event for the logged-in person. Analytics must never break a request, so
  # any failure is logged and ignored.
  def capture_event(event, properties = {}, user: current_user)
    return unless user
    PostHog.capture(distinct_id: user.posthog_distinct_id, event: event, properties: properties)
  rescue StandardError => error
    Rails.logger.warn("PostHog capture failed: #{error.message}")
  end

  def require_user!
    redirect_to start_path, alert: "Log in first." unless current_user
  end

  # Admins are made from the command line: bin/rails "clanker:admin[someone@example.com]"
  def require_admin!
    raise ActionController::RoutingError, "Not Found" unless current_user&.admin?
  end

  def submit_to_ari(project)
    Ari.submit(project, thumbnail_url: ari_screenshot_url(project.signed_id(purpose: :ari_screenshot)))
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
