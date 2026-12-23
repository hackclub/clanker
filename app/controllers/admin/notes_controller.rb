# Notes reviewers share about a project or a person. Their owner never sees them.
class Admin::NotesController < ApplicationController
  before_action :require_reviewer!

  def update
    record = params[:kind] == "project" ? Project.find(params[:id]) : User.find(params[:id])
    owner = record.is_a?(Project) ? record.user : record
    return head(:forbidden) if owner == current_user && !Rails.env.development?

    previous, text = record.review_notes.to_s, params[:note].to_s.strip.first(5000)
    record.update_column(:review_notes, text.presence)
    if record.is_a?(Project) && previous != text
      record.submissions.order(:created_at).last&.log("note_updated", current_user, previous: previous, text: text)
    end
    head :no_content
  end
end
