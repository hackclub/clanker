# The only way to see a review's screen recording: reviewers any time, the maker once there's a verdict.
# Both get sent to a link that stops working after a while (long enough to watch it and skip around).
class RecordingsController < ApplicationController
  include ActiveStorage::SetCurrent
  before_action :require_user!

  def show
    submission = Submission.find(params[:id])
    allowed = submission.reviewable_by?(current_user) || (submission.user == current_user && !submission.pending?)
    raise ActiveRecord::RecordNotFound unless allowed && submission.recording.attached?
    redirect_to submission.recording.url(expires_in: 1.hour), allow_other_host: true
  end
end
