# Lets Ari's reviewers see a shipped project's screenshot without logging in here. The link holds
# a signed token that only we can make, and stays the same for as long as a review takes.
class AriScreenshotsController < ApplicationController
  include ActiveStorage::SetCurrent

  def show
    project = Project.find_signed!(params[:token], purpose: :ari_screenshot)
    raise ActiveRecord::RecordNotFound unless project.screenshot.attached?
    redirect_to project.screenshot.url(expires_in: 5.minutes), allow_other_host: true
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    raise ActiveRecord::RecordNotFound
  end
end
