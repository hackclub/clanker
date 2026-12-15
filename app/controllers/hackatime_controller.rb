class HackatimeController < ApplicationController
  before_action :require_user!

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
    current_user.update!(hackatime_token: token, hackatime_uid: me["id"].to_s)
    redirect_to projects_path, notice: "Hackatime linked."
  rescue OauthClient::Error => error
    Rails.logger.warn("Hackatime link failed: #{error.message}")
    redirect_to projects_path, alert: "Hackatime wasn't linked. Try again."
  end
end
