# One ship of a project, frozen as it was shipped, and everything reviewers did with it.
# Ported from Taiyaki (https://github.com/hackclub/taiyaki, MIT).
#
# pending -> approved -> paid
#    \____________\-----> rejected: the project is un-shipped, and shipping again makes a new submission
# An approved one has two flags, both for admins to work off: pending fraud (until the fraud check is
# cleared) and pending fulfillment (until it's paid, which needs the fraud check first).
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
    "Screenshot shows the actual project",
    # Saved by position, so only ever add to the end.
    "Personal project: not schoolwork, paid work, or made for another hackathon",
    "Allowed kind of project: not Scratch or block coding, a notebook, or competitive programming answers",
    "Demo loads within 30 seconds, and isn't on Streamlit or Render",
    "Art, 3D models and sound are at most 30% of the approved hours",
    "Hardware only: parts list, schematic and PCB files or wiring diagram, editable CAD files (not only STL), firmware",
    "Made with care: it does what the maker says, and isn't generic AI output"
  ].freeze

  # What the guidelines want written down besides the hours.
  EVIDENCE = %i[technical_features hours_reason duplicate_reason age_reason].freeze

  # What Claude can say about a ship, with how long each text may be, and what each outcome can't do without.
  CLAUDE_TEXTS = { technical_features: 2000, analysis: 5000, feedback: 5000, duplicate_reason: 2000, reasoning: 10_000, originality: 5000, flag: 2000 }.freeze
  CLAUDE_OUTCOMES = { "approved" => %w[technical_features analysis reasoning originality], "rejected" => %w[feedback reasoning], "manual_review" => %w[flag] }.freeze
  # The ones that go in the reviewer's draft. The others are only shown next to it.
  CLAUDE_DRAFTS = %w[technical_features analysis feedback duplicate_reason].freeze

  # The reviewer's screen recording, if they made one. It goes to the maker with the verdict.
  RECORDING_TYPES = %w[video/mp4 video/webm video/quicktime].freeze
  RECORDING_MAX = 90.megabytes

  belongs_to :project
  belongs_to :reviewed_by, class_name: "User", optional: true
  belongs_to :escalated_by, class_name: "User", optional: true
  belongs_to :claimed_by, class_name: "User", optional: true
  belongs_to :paid_by, class_name: "User", optional: true
  belongs_to :fraud_checked_by, class_name: "User", optional: true
  has_one_attached :recording
  has_many :events, class_name: "ReviewEvent", dependent: :destroy

  enum :status, { pending: "pending", approved: "approved", rejected: "rejected" }, validate: true
  validate :recording_is_a_video, if: -> { attachment_changes.key?("recording") }

  # The history line of the verdict just made here, which carries the DM.
  attr_reader :verdict

  scope :queue, -> { pending.where(escalated_at: nil) }
  scope :second_review, -> { pending.where.not(escalated_at: nil) }
  # Waiting with a draft from Claude that a person only has to check. outcome: "approved" or "rejected".
  scope :claude_drafts, ->(outcome) { queue.where("claude_review->>'outcome' = ?", outcome) }
  scope :unpaid, -> { approved.where(paid_at: nil) }
  scope :fraud_pending, -> { unpaid.where(fraud_checked_at: nil) }
  scope :paid, -> { where.not(paid_at: nil) }
  scope :free_for, ->(user) {
    where("claimed_by_id IS NULL OR claimed_by_id = ? OR claim_heartbeat_at < ?", user.id, CLAIM_LASTS.ago)
  }
  scope :not_owned_by, ->(user) { where.not(project_id: user.projects.select(:id)) }

  def user = project.user
  def plan_info = Plan.find(plan)
  def hours_needed = project.hours_needed_for(plan_info)
  def tracked_hours = exact_hours(tracked_seconds)
  # The most that can normally be approved: AI coding counts for a third.
  def counted_hours = exact_hours(Clanker.counted_seconds(tracked_seconds, [ ai_seconds.to_i, tracked_seconds ].min))
  def ai_hours = exact_hours([ ai_seconds.to_i, tracked_seconds ].min)
  # How much of the tracked time came from one of its Hackatime projects. nil if Hackatime hasn't told us.
  def project_hours(name) = hackatime_projects.one? ? tracked_hours : project_seconds[name]&.then { |seconds| exact_hours(seconds) }
  # The least a reviewer can approve. Projects shipped before the AI rule get their plan even if the
  # hours we may report for them are now lower than it needs.
  def minimum_hours = project.plan_by_tracked_hours? ? [ hours_needed, counted_hours ].min : hours_needed
  def over_age? = user.age.to_i > Clanker::MAX_AGE
  def paid? = paid_at.present?
  def unpaid? = approved? && !paid?
  def fraud_pending? = unpaid? && fraud_checked_at.nil?
  def fulfillment_pending? = unpaid?
  def escalated? = escalated_at.present?

  # --- Telescreen: the Fraud Squad checks the hours of everything a reviewer approved ---

  def telescreen_waiting? = Telescreen.on? && unpaid? && telescreen_result.nil?
  def telescreen_fraud? = telescreen_result == "fraud"
  # What the final check starts from: the reviewer's hours, minus what the Fraud Squad took off.
  def payable_hours = [ (approved_hours || counted_hours) - telescreen_deduction.to_d, 0.to_d ].max

  # Where an approved ship is, in a few words for the queue and the review page. A reviewer sees their own
  # project in the queue too, and must not find out there that it's held for fraud.
  def approved_label(person)
    return "Paid" if paid?
    return "Approved" unless reviewable_by?(person)
    return "Approved, but Telescreen found fraud" if telescreen_fraud?
    telescreen_waiting? ? "Approved, waiting for Telescreen" : "Approved"
  end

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

  # --- Evidence from other services, kept so the justification doesn't change later ---

  # AI time, the days they worked and the time per Hackatime project. False if Hackatime couldn't tell us everything.
  def measure_hackatime!
    split = project_seconds.present? || !hackatime_projects.many?
    return true if ai_seconds && work_dates.present? && split
    return false unless user.hackatime_connected?
    update!(ai_seconds: Providers.hackatime_ai_seconds(user, hackatime_projects, until_time: created_at)) if ai_seconds.nil?
    if work_dates.blank?
      update!(work_dates: hackatime_projects.index_with { |name| Providers.hackatime_work_dates(user, name, until_time: created_at) }.compact)
    end
    unless split
      totals = Providers.hackatime_stats(user, until_time: created_at)[:totals]
      update!(project_seconds: hackatime_projects.index_with { |name| totals.fetch(name, 0) })
    end
    ai_seconds.present?
  rescue OauthClient::Error => error
    Rails.logger.warn("Hackatime evidence failed: #{error.message}")
    false
  end

  # The same repo, already approved for another project here.
  def approved_here
    repo = Ships.normalize(repo_url)
    Submission.approved.where.not(project_id: project_id).pluck(:project_id, :repo_url, :approved_hours)
      .filter_map { |id, url, hours| "Clanker project ##{id}: #{hours&.to_s("F")} hours" if repo && Ships.normalize(url) == repo }
  end

  # Looks for this repo in every program. If Ships is down, an earlier answer is kept, and check_evidence
  # won't let this through as if nothing had been found.
  def find_duplicates!
    @ships_down = false
    elsewhere = Ships.lookup(code_url: repo_url, slack_id: nil)[:same_repo].map { |ship| "#{ship.program || "Unknown program"}: #{ship.hours || "?"} hours" }
    update!(approved_elsewhere: (approved_here + elsewhere).join(", "))
  rescue Ships::Error
    @ships_down = true
    update!(approved_elsewhere: approved_here.join(", ")) if approved_elsewhere.blank?
  end

  # Whether find_duplicates! got to ask every program, rather than finding Ships down.
  def duplicates_checked? = @ships_down == false

  # --- Claude's review: a draft for a person to check. It never decides anything. ---

  def claude_verdict = { "approved" => "would approve", "rejected" => "would send back", "manual_review" => "needs a person" }[claude_review["outcome"]]

  # Fills in the draft, but never over something a reviewer wrote. What it can't judge goes to second review.
  def take_claude_review!(review)
    review = review.to_h.stringify_keys.transform_values { |text| text.to_s.gsub("\r\n", "\n").strip }.compact_blank
    needed = CLAUDE_OUTCOMES[review["outcome"]] or refuse "The outcome has to be one of: #{CLAUDE_OUTCOMES.keys.join(", ")}."
    missing = needed - review.keys
    refuse "#{review["outcome"]} also needs: #{missing.join(", ")}." if missing.any?
    too_long = CLAUDE_TEXTS.select { |key, max| review[key.to_s].to_s.length > max }
    refuse "Too long: #{too_long.map { |key, max| "#{key} (at most #{max} characters)" }.join(", ")}." if too_long.any?
    with_lock do
      refuse "This has already been reviewed." unless pending?
      refuse "Someone is reviewing this right now." if claim_active?
      CLAUDE_DRAFTS.each { |key| self[key] = review[key] if self[key].blank? || self[key] == claude_review[key] }
      assign_attributes(escalated_at: Time.current, escalated_by: nil, escalation_note: review["flag"]) if review["outcome"] == "manual_review" && !escalated?
      update!(claude_review: review, claude_reviewed_at: Time.current)
      log "claude_reviewed", nil, outcome: review["outcome"]
    end
    self
  end

  # --- Decisions ---

  # evidence: any of EVIDENCE. What's left out stays as it was.
  def save_draft!(by:, hours:, feedback:, analysis:, **evidence)
    decide(by) do
      refuse "This has already been reviewed." unless pending?
      update!(approved_hours: parse_hours(hours, blank_ok: true), feedback: feedback.presence, analysis: analysis.presence, **clean(evidence))
    end
  end

  def approve!(by:, hours:, feedback:, analysis:, **evidence)
    decide(by) do
      refuse "This has already been reviewed." unless pending?
      hours = parse_hours(hours)
      refuse "Write your analysis first: Hack Club needs the reviewer's comments on every approved project." if analysis.blank?
      unless by.admin?
        refuse "Hackatime couldn't tell us how much of this was AI coding. Reload the page to try again, or send it to second review." if ai_seconds.nil?
        refuse "You can't approve more than #{counted_hours} hours (#{tracked_hours} tracked, with AI coding counted as a third). Send it to second review if it needs more." if hours > counted_hours
        refuse "#{plan_info.name} needs #{minimum_hours.to_d.to_s("F").delete_suffix(".0")} hours, so #{hours.to_s("F")} isn't enough. Send it back, or send it to second review." if hours < minimum_hours
      end
      evidence = clean(evidence)
      check_evidence(hours, evidence, by: by)
      now = Time.current
      update!(status: "approved", approved_hours: hours, feedback: feedback.presence, analysis: analysis, **evidence,
        reviewed_by: by, reviewed_at: now, **NO_CLAIM)
      project.update!(approved_at: now, reviewed_by: by, review_note: feedback.presence)
      @verdict = log "approved", by, hours: hours.to_s("F"), feedback: feedback.presence, analysis: analysis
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
      @verdict = log for_good ? "rejected_for_good" : "sent_back", by, feedback: feedback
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

  # Failing the fraud check is send_back!, usually for good.
  def clear_fraud!(by:)
    decide(by) do
      refuse "Only admins can do the fraud check." unless by.admin?
      refuse "There's no fraud check to do here." unless fraud_pending?
      update!(fraud_checked_at: Time.current, fraud_checked_by: by)
      log "fraud_cleared", by
    end
  end

  # Fulfillment: an admin confirms the hours and the justification, and that the plan was bought.
  def pay!(by:, hours:, note:, justification:, **evidence)
    decide(by) do
      refuse "Only admins can do the final check." unless by.admin?
      refuse "This has already been paid for." if paid?
      refuse "Approve it first." unless approved?
      refuse "Telescreen found fraud, so this can't be paid." if telescreen_fraud?
      refuse "Telescreen hasn't checked this yet, so it can't be paid." if telescreen_waiting?
      refuse "Clear the fraud check first." if fraud_pending?
      edited = edited_justification(justification)
      hours = parse_hours(hours)
      refuse "Add a note explaining why you changed it to #{hours.to_s("F")} hours." if note.blank? && hours != payable_hours
      evidence = clean(evidence)
      check_evidence(hours, evidence, by: by, note: note)
      now = Time.current
      reviewer_hours = approved_hours
      update!(approved_hours: hours, paid_at: now, paid_by: by, payment_note: note.presence, justification: edited, **evidence, **NO_CLAIM)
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

  def exact_hours(seconds) = BigDecimal(seconds * 10 / 3600) / 10 # rounded down, exact so it compares cleanly

  def clean(evidence)
    evidence.assert_valid_keys(*EVIDENCE)
    evidence.transform_values { |text| text.to_s.strip.presence }
  end

  # Without these, a spot-check can fail the project and fine the program.
  def check_evidence(hours, evidence, by:, note: nil)
    written = EVIDENCE.index_with { |key| evidence.fetch(key) { self[key] } }
    refuse "List the specific technical features, like \"OAuth login, REST API, Postgres\"." if written[:technical_features].to_s.length < 20
    # The justification already says what the Fraud Squad took off.
    deducted = telescreen_deduction && hours == payable_hours && hours >= minimum_hours && approved_hours == counted_hours && ai_seconds
    if !deducted && (hours != counted_hours || hours < minimum_hours || ai_seconds.nil?) && written[:hours_reason].blank? && note.blank?
      refuse "Say why it's #{hours.to_s("F")} hours (tracked: #{tracked_hours}, counted: #{counted_hours}#{", AI time unknown" if ai_seconds.nil?})."
    end
    refuse "This repo was already approved (#{approved_elsewhere}). Say why this is new work, or send it back." if approved_elsewhere.present? && written[:duplicate_reason].blank?
    if @ships_down && approved_elsewhere.blank? && !(by.admin? && written[:duplicate_reason].present?)
      refuse "Ships is down, so we can't check if another program already approved this repo. Try again in a few minutes.#{" Or look it up yourself and write what you found under \"If this repo was approved before\"." if by.admin?}"
    end
    refuse "They're over #{Clanker::MAX_AGE} now, so say why it still counts." if over_age? && written[:age_reason].blank?
  end

  def recording_is_a_video
    return unless recording.attached?
    errors.add(:recording, "must be an MP4, WebM or MOV video") unless RECORDING_TYPES.include?(recording.blob.content_type)
    errors.add(:recording, "must be 90 MB or smaller") if recording.blob.byte_size > RECORDING_MAX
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
