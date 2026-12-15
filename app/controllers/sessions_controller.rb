class SessionsController < ApplicationController
  rate_limit to: 20, within: 1.minute, only: [ :new, :callback ], with: -> { redirect_to start_path, alert: "Slow down a little and try again." }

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

    log_in(user)
    redirect_to projects_path
  rescue OauthClient::Error, KeyError => error
    Rails.logger.warn("Hack Club login failed: #{error.message}")
    redirect_to start_path, alert: "Hack Club login didn't work. Try again."
  end

  def destroy
    reset_session
    redirect_to root_path, notice: "Logged out."
  end

  # Development only (see routes): log in without OAuth as a made-up, verified admin who has
  # one project with enough hours, so the whole flow can be clicked through offline.
  def dev
    user = User.find_or_create_by!(hca_id: User::DEV_HCA_ID) do |u|
      u.assign_attributes(email: "dev@example.com", name: "Demo Hacker", first_name: "Demo", last_name: "Hacker",
        birthday: 16.years.ago.to_date.iso8601, verification_status: "verified", admin: true,
        address_line1: "15 Falls Road", city: "Shelburne", state: "VT", postal_code: "05482", country: "US")
    end
    if user.projects.none?
      user.projects.create!(name: "Pocket synth", repo_url: "https://github.com/hackclub/clanker", plan: Plan.keys.first,
        hackatime_projects: [ "pocket-synth" ], tracked_seconds: (3.2 * 3600).to_i, synced_at: Time.current)
    end
    log_in(user)
    redirect_to projects_path
  end
end
