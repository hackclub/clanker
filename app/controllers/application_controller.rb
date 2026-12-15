class ApplicationController < ActionController::Base
  helper_method :current_user

  private

  def current_user
    @current_user ||= User.find_by(id: session[:user_id]) if session[:user_id]
  end

  def require_user!
    redirect_to start_path, alert: "Log in first." unless current_user
  end

  # Admins are made from the command line: bin/rails "clanker:admin[someone@example.com]"
  def require_admin!
    raise ActionController::RoutingError, "Not Found" unless current_user&.admin?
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
