# The only way to see a project's screenshot: its owner and reviewers get sent to a link that
# stops working after a few minutes.
class ScreenshotsController < ApplicationController
  include ActiveStorage::SetCurrent
  before_action :require_user!

  def show
    project = current_user.projects.find_by(id: params[:id])
    project ||= Project.where(id: Submission.select(:project_id)).find(params[:id]) if current_user.can_review?
    raise ActiveRecord::RecordNotFound unless project&.screenshot&.attached?
    redirect_to project.screenshot.url(expires_in: 5.minutes), allow_other_host: true
  end
end
