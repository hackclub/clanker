# One ship of a project, frozen as it was shipped, and everything reviewers did with it.
# Ported from Taiyaki (https://github.com/hackclub/taiyaki, MIT).
#
# pending -> approved -> paid (the final check, admins only)
#    \____________\-----> rejected: the project is un-shipped, and shipping again makes a new submission
class Submission < ApplicationRecord
  # Something a reviewer isn't allowed to do. The message is shown to them.
  class Refused < StandardError; end

  # The review page checks in every 30 seconds. After three misses the claim is up for grabs.
  CLAIM_LASTS = 90.seconds
  NO_CLAIM = { claimed_by_id: nil, claimed_at: nil, claim_heartbeat_at: nil }.freeze

  CHECKLIST = [
    "README exists with setup/run instructions",
    "The link works without building from source",
    "Code repo is public and accessible",
    "Code is original (not a tutorial clone or plagiarism)",
    "Commits show progress that matches the claimed hours",
    "Hours are proportional to the project's scope",
    "Screenshot shows the actual project"
  ].freeze

  belongs_to :project
  belongs_to :reviewed_by, class_name: "User", optional: true
  belongs_to :escalated_by, class_name: "User", optional: true
  belongs_to :claimed_by, class_name: "User", optional: true
  belongs_to :paid_by, class_name: "User", optional: true
  has_many :events, class_name: "ReviewEvent", dependent: :destroy

  enum :status, { pending: "pending", approved: "approved", rejected: "rejected" }, validate: true

  scope :queue, -> { pending.where(escalated_at: nil) }
  scope :second_review, -> { pending.where.not(escalated_at: nil) }
  scope :unpaid, -> { approved.where(paid_at: nil) }
  scope :paid, -> { where.not(paid_at: nil) }
  scope :free_for, ->(user) {
    where("claimed_by_id IS NULL OR claimed_by_id = ? OR claim_heartbeat_at < ?", user.id, CLAIM_LASTS.ago)
  }
  scope :not_owned_by, ->(user) { where.not(project_id: user.projects.select(:id)) }

  def user = project.user
  def plan_info = Plan.find(plan)
  def hours_needed = project.hours_needed_for(plan_info)
  def tracked_hours = BigDecimal(tracked_seconds * 10 / 3600) / 10 # rounded down, exact so it compares cleanly
  def paid? = paid_at.present?
  def unpaid? = approved? && !paid?
  def escalated? = escalated_at.present?

  # Hours are worth money, so nobody reviews their own project. (In development there's only you.)
  def reviewable_by?(person) = person.can_review? && (person != user || Rails.env.development?)

  # Whether this person can still decide something here.
  def open_to?(person)
    return false unless reviewable_by?(person)
    (pending? && (!escalated? || person.admin?)) || (unpaid? && person.admin?)
  end

  # --- Claims: two people shouldn't review the same project at once ---

  def claim_active? = claimed_by_id.present? && claim_heartbeat_at.present? && claim_heartbeat_at > CLAIM_LASTS.ago
  def claimed_by_other?(person) = claim_active? && claimed_by_id != person.id

  # True if this person holds the claim afterwards. Only takes over an active claim when forced.
  def claim!(person, force: false)
    with_lock do
      next false if claimed_by_other?(person) && !force
      now = Time.current
      update!(claimed_by: person, claim_heartbeat_at: now, claimed_at: claimed_by_id == person.id ? claimed_at || now : now)
      true
    end
  end

  # Keeps a claim alive. False if it isn't this person's any more.
  def heartbeat!(person)
    Submission.where(id: id, claimed_by_id: person.id).update_all(claim_heartbeat_at: Time.current).positive?
  end

  def release!(person)
    Submission.where(id: id, claimed_by_id: person.id).update_all(NO_CLAIM)
  end

  # --- Decisions ---

  def save_draft!(by:, hours:, feedback:, analysis:)
    decide(by) do
      refuse "This has already been reviewed." unless pending?
      update!(approved_hours: parse_hours(hours, blank_ok: true), feedback: feedback.presence, analysis: analysis.presence)
    end
  end

  def approve!(by:, hours:, feedback:, analysis:)
    decide(by) do
      refuse "This has already been reviewed." unless pending?
      hours = parse_hours(hours)
      refuse "Write your analysis first: Hack Club needs the reviewer's comments on every approved project." if analysis.blank?
      unless by.admin?
        refuse "You can't approve more than the #{tracked_hours} hours Hackatime tracked. Send it to second review if it needs more." if hours > tracked_hours
        refuse "#{plan_info.name} needs #{hours_needed} hours, so #{hours} isn't enough. Send it back, or send it to second review." if hours < hours_needed
      end
      now = Time.current
      update!(status: "approved", approved_hours: hours, feedback: feedback.presence, analysis: analysis,
        reviewed_by: by, reviewed_at: now, **NO_CLAIM)
      project.update!(approved_at: now, reviewed_by: by, review_note: feedback.presence)
      log "approved", by, hours: hours.to_s("F"), feedback: feedback.presence, analysis: analysis
    end
  end

  # Un-ships the project and shows the feedback to its owner. Unless it's for good, they can fix it and ship again.
  def send_back!(by:, feedback:, for_good: false)
    decide(by) do
      refuse "This has already been paid for." if paid?
      refuse "This has already been sent back." if rejected?
      refuse "Say what needs fixing, so they know." if feedback.blank?
      now = Time.current
      # An approval keeps its reviewer; the history says who undid it.
      reviewer = approved? ? {} : { reviewed_by: by, reviewed_at: now }
      update!(status: "rejected", feedback: feedback, **reviewer, **NO_CLAIM)
      project.update!(shipped_at: nil, approved_at: nil, reviewed_by: by, review_note: feedback,
        rejected_for_good_at: for_good ? now : nil)
      log for_good ? "rejected_for_good" : "sent_back", by, feedback: feedback
    end
  end

  # Second review: only admins can decide it from here.
  def escalate!(by:, note:)
    decide(by) do
      refuse "Only projects waiting for review can go to second review." unless pending?
      refuse "This is already in second review." if escalated?
      refuse "Say why an admin needs to look at it." if note.blank?
      update!(escalated_at: Time.current, escalated_by: by, escalation_note: note, **NO_CLAIM)
      log "escalated", by, note: note
    end
  end

  def return_to_queue!(by:)
    decide(by) do
      refuse "This isn't in second review." unless pending? && escalated?
      update!(escalated_at: nil, escalated_by: nil, escalation_note: nil, **NO_CLAIM)
      log "returned_to_queue", by
    end
  end

  # The final check: an admin confirms the hours and the justification, and that the plan was bought.
  def pay!(by:, hours:, note:, justification:)
    decide(by) do
      refuse "Only admins can do the final check." unless by.admin?
      refuse "This has already been paid for." if paid?
      refuse "Approve it first." unless approved?
      edited = edited_justification(justification)
      hours = parse_hours(hours)
      if note.blank? && hours != approved_hours && (hours > tracked_hours || hours < hours_needed)
        refuse "Add a note explaining why it's #{hours.to_s("F")} hours (tracked: #{tracked_hours}, needed: #{hours_needed})."
      end
      now = Time.current
      reviewer_hours = approved_hours
      update!(approved_hours: hours, paid_at: now, paid_by: by, payment_note: note.presence, justification: edited, **NO_CLAIM)
      project.update!(fulfilled_at: now)
      log "paid", by, hours: hours.to_s("F"), reviewer_hours: reviewer_hours&.to_s("F"), note: note.presence, justification_edited: edited.present?
    end
  end

  def full_justification = justification.presence || Justification.new(self).to_s

  def log(action, person, **details)
    events.create!(action: action, user: person, details: details.compact)
  end

  private

  # Everything that changes a verdict happens one at a time, and only by people allowed to make it.
  def decide(person)
    with_lock do
      refuse "Only reviewers can do that." unless person.can_review?
      refuse "You can't review your own project." unless reviewable_by?(person)
      refuse "This is in second review, so only an admin can decide it." if pending? && escalated? && !person.admin?
      refuse "Only admins can change a reviewed project." if !pending? && !person.admin?
      yield
    end
    self
  end

  def refuse(message) = raise(Refused, message)

  def parse_hours(value, blank_ok: false)
    return nil if blank_ok && value.blank?
    hours = BigDecimal(value.to_s, exception: false)
    refuse "Enter the approved hours as a number, 0 or more." unless hours&.finite? && hours.between?(0, 9999)
    hours.round(2)
  end

  # nil unless someone really changed the generated text, so it keeps up with the hours and note.
  def edited_justification(text)
    text = text.to_s.gsub("\r\n", "\n").strip
    return nil if text.blank? || text == Justification.new(self).to_s.strip
    missing = Justification.missing_lines(text)
    refuse "The justification still needs: #{missing.join(" / ")}" if missing.any?
    text
  end
end
