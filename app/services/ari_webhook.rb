# Applies one verified webhook from Ari to the project it's about.
class AriWebhook
  # Ari's name for a field reviewers can correct => ours. (They can also change the thumbnail,
  # author names and track, which we don't copy.)
  FIELDS = { "title" => :name, "description" => :description, "repo_url" => :repo_url,
             "demo_url" => :playable_url, "hackatime_projects" => :hackatime_projects }.freeze

  attr_reader :project

  def initialize(payload, delivery_id:)
    @payload, @delivery_id = payload, delivery_id
    @event = payload["event"].to_s
    @review = payload["review"].is_a?(Hash) ? payload["review"] : {}
    @project = Project.find_by_ari_external_id(payload["external_id"])
  end

  # Returns the name of the analytics event to record, if the decision changed something.
  # Saving the delivery and its effects together means a retry can never half-apply.
  def apply
    project.with_lock do
      AriDelivery.create!(delivery_id: @delivery_id, event: @event, project: project)
      if current_ship?
        dispatch
      else
        Rails.logger.info("Ari #{@event} ignored: project #{project.id} has moved on from that ship")
        nil
      end
    end
  rescue ActiveRecord::RecordNotUnique
    nil # a retry of something already handled
  end

  private

  # Decisions about an older ship, or one an admin decided here, no longer count.
  # With no ID saved, our send worked but its answer never reached us.
  def current_ship?
    return project.ari_id == @payload["id"] if project.ari_id.present?
    project.shipped? && !project.approved?
  end

  def dispatch
    case @event
    when "ship.updated" then copy_corrections
    when "review.fraud" then save_fraud_result
    when "review.approved", "review.changes", "review.rejected", "review.reverted", "review.requeued"
      # The plan is already bought, so there's nothing to undo here. Admins see what Ari said.
      return keep_for_admins if project.fulfilled?
      decide
    else
      Rails.logger.warn("Ari sent an event we don't know: #{@event.first(80)}")
      nil
    end
  end

  def decide
    saved = { ari_id: @payload["id"], ari_error: nil, reviewed_by: nil, ari_review: review_details,
              review_note: @review["note_to_maker"].presence, approved_at: nil, approved_seconds: nil }
    case @event
    when "review.approved"
      project.update!(**saved, approved_at: Time.current, approved_seconds: @review["approved_seconds"],
        shipped_at: project.shipped_at || project.ari_sent_at || Time.current)
      "project_approved"
    when "review.requeued"
      # Back in the queue, even if the earlier decision had un-shipped it.
      project.update!(**saved, shipped_at: project.shipped_at || project.ari_sent_at || Time.current)
      nil
    else
      # Changes, rejected and reverted all un-ship it, so the person can fix it and ship again.
      project.update!(**saved, shipped_at: nil,
        review_note: saved[:review_note] || "The reviewer didn't leave a note. Ask in Slack if you're not sure what to fix.")
      "project_sent_back"
    end
  end

  def keep_for_admins
    project.update!(ari_review: review_details)
    nil
  end

  def save_fraud_result
    project.update!(ari_review: project.ari_review.merge("fraud" => @payload["fraud"]))
    nil
  end

  def review_details = @review.slice("audit_note", "justification", "fields", "reviewer").merge("event" => @event)

  def copy_corrections
    changed = Array(@payload["changes"]).filter_map { |change| change["field"] if change.is_a?(Hash) }
    ship = @payload["ship"].is_a?(Hash) ? @payload["ship"] : {}
    project.assign_attributes(FIELDS.slice(*changed & ship.keys).to_h { |theirs, ours| [ ours, ship[theirs] ] })
    unless project.save
      Rails.logger.warn("Ari correction not copied to project #{project.id}: #{project.errors.full_messages.to_sentence}")
    end
    nil
  end
end
