class HackatimeController < ApplicationController
  before_action :require_user!
  rate_limit to: 20, within: 1.minute, with: -> { redirect_to projects_path, alert: "Slow down a little and try again." }

  def connect
    redirect_to Providers.hackatime.authorize_url(redirect_uri: hackatime_callback_url, state: new_oauth_state),
      allow_other_host: true
  rescue OauthClient::NotConfigured
    redirect_to projects_path, alert: "Hackatime linking isn't set up yet."
  end

  def callback
    return redirect_to(projects_path, alert: "Hackatime wasn't linked. Try again.") if params[:error].present? || !valid_oauth_state?

    client = Providers.hackatime
    token = client.exchange(code: params[:code].to_s, redirect_uri: hackatime_callback_url)
    me = client.get("/api/v1/authenticated/me", token)
    uid = me["id"].to_s
    return redirect_to(projects_path, alert: "Hackatime wasn't linked. Try again.") if uid.blank?
    # One Hackatime account per person, or the same hours could be claimed from two accounts.
    if User.where(hackatime_uid: uid).where.not(id: current_user.id).exists?
      return redirect_to(projects_path, alert: "That Hackatime account is already linked to a different Clanker account.")
    end
    current_user.update!(hackatime_token: token, hackatime_uid: uid)
    capture_event("hackatime_linked")
    # First time here: go straight on to making a project instead of leaving them to find the button.
    if current_user.projects.none? && !Clanker.closed?
      redirect_to new_project_path, notice: "Hackatime linked. Now name your project."
    else
      redirect_to projects_path, notice: "Hackatime linked."
    end
  rescue OauthClient::Error => error
    Rails.logger.warn("Hackatime link failed: #{error.message}")
    redirect_to projects_path, alert: "Hackatime wasn't linked. Try again."
  end
end
