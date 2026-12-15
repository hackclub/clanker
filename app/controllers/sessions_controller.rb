class SessionsController < ApplicationController
  def new
    redirect_to Providers.hack_club.authorize_url(redirect_uri: auth_callback_url, state: new_oauth_state),
      allow_other_host: true
  rescue OauthClient::NotConfigured
    redirect_to start_path, alert: "Hack Club login isn't set up yet."
  end

  def callback
    return redirect_to(start_path, alert: "Login was cancelled or expired. Try again.") if params[:error].present? || !valid_oauth_state?

    client = Providers.hack_club
    token = client.exchange(code: params[:code].to_s, redirect_uri: auth_callback_url)
    identity = Providers.hack_club_identity(token)

    user = User.find_or_initialize_by(hca_id: identity.fetch("id"))
    user.apply_identity(identity)
    user.hca_token = token
    user.save!

    reset_session
    session[:user_id] = user.id
    redirect_to projects_path
  rescue OauthClient::Error, KeyError => error
    Rails.logger.warn("Hack Club login failed: #{error.message}")
    redirect_to start_path, alert: "Hack Club login didn't work. Try again."
  end

  def destroy
    reset_session
    redirect_to root_path, notice: "Logged out."
  end

  # Development only (see routes): log in without OAuth.
  def dev
    user = User.find_or_create_by!(hca_id: "dev") { |u| u.email = "dev@example.com"; u.name = "Dev User" }
    reset_session
    session[:user_id] = user.id
    redirect_to projects_path
  end
end
