class SessionsController < ApplicationController
  rate_limit to: 20, within: 1.minute, only: [ :new, :callback ], with: -> { redirect_to start_path, alert: "Slow down a little and try again." }

  def new
    session[:plan] = params[:plan] if Plan.keys.include?(params[:plan])
    # The app they came from, if any. The link says so when it opened their real browser, which can't tell.
    session[:from_app] = ApplicationHelper::IN_APP_BROWSERS.key?(params[:from]) ? params[:from] : helpers.in_app_browser
    email = EmailToken.read(params[:email_token]) || session[:email] # filled in for them over there
    redirect_to Providers.hack_club.authorize_url(redirect_uri: auth_callback_url, state: new_oauth_state, login_hint: email),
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
    is_new_user = user.new_record?
    user.apply_identity(identity)
    user.hca_token = token
    user.save!

    plan, from_app = session[:plan], session[:from_app] # logging in starts a new session
    log_in(user)
    session[:plan] = plan if plan
    identify_in_posthog(user)
    capture_event("user_logged_in", { is_new_user: is_new_user, picked_plan: plan, from_app: from_app,
      left_app: (helpers.in_app_browser.nil? if from_app) }.compact, user: user)
    PostHogLogs.info("user logged in", is_new_user: is_new_user, posthogDistinctId: user.posthog_distinct_id)
    redirect_to projects_path, notice: ("You're in! That was the boring part." if is_new_user)
  rescue OauthClient::Error, KeyError => error
    Rails.logger.warn("Hack Club login failed: #{error.message}")
    redirect_to start_path, alert: "Hack Club login didn't work. Try again."
  end

  def destroy
    capture_event("user_logged_out")
    reset_session
    flash[:posthog_reset] = true # the layout calls posthog.reset() once, so the next visitor starts clean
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
        hackatime_projects: [ "pocket-synth" ], tracked_seconds: (4.2 * 3600).to_i, synced_at: Time.current)
    end
    log_in(user)
    identify_in_posthog(user)
    redirect_to projects_path
  end

  private

  # Sets the person's properties on the stable distinct id (the user's primary key). Analytics must
  # never break login, so any failure is logged and ignored.
  def identify_in_posthog(user)
    PostHog.identify(distinct_id: user.posthog_distinct_id, properties: user.posthog_properties)
  rescue StandardError => error
    Rails.logger.warn("PostHog identify failed: #{error.message}")
  end
end
