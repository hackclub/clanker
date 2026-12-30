# One line of a submission's history: who did what, and when. Never edited, except to keep track
# of the Slack DM and the email a verdict sends.
class ReviewEvent < ApplicationRecord
  ACTIONS = %w[approved sent_back rejected_for_good escalated returned_to_queue fraud_cleared paid note_updated
    telescreen_sent telescreen_result telescreen_reopened claude_reviewed].freeze
  # One still "sending" after this long was cut off, for example by a deploy, and can be sent again.
  SENDING_TAKES = 10.minutes

  belongs_to :submission
  belongs_to :user, optional: true
  validates :action, inclusion: { in: ACTIONS }

  # Verdicts that tell the maker something.
  scope :with_dm, -> { where.not(dm_text: nil) }
  # Neither the DM nor the email got through, so the maker only knows if they look at their projects page.
  scope :not_told, -> {
    with_dm.where(dm_sent_at: nil, email_sent_at: nil)
      .where("(dm_error IS NOT NULL AND email_error IS NOT NULL) OR review_events.created_at < ?", SENDING_TAKES.ago)
  }

  # Approved before Clanker sent anything, so there's no message at all yet. Paid ones have their plan already.
  scope :never_told, -> { where(action: "approved", dm_text: nil, submission: Submission.unpaid) }

  # Like the DM a new verdict gets, for one of the never_told. Only one job can win this, so nobody hears twice.
  def tell_late!(projects_url:)
    return unless self.class.never_told.where(id: id).update_all(dm_text: compose_dm(projects_url: projects_url)) == 1
    reload
    [ :deliver_dm!, :deliver_email! ].each do |deliver|
      public_send(deliver)
    rescue StandardError => error
      Rails.error.report(error) # Saved on the event too. The other one should still go out.
    end
  end

  # What the maker gets on Slack, in Slack's markup. The confirm window shows exactly this.
  def compose_dm(projects_url:)
    words = wording(maker: SlackBot.escape(submission.user.public_name), project: "*#{SlackBot.escape(submission.name)}*",
      projects_page: "<#{projects_url}|your projects page>")
    feedback = SlackBot.escape(details["feedback"]).strip.lines.map { |line| "> #{line.chomp}" }.join("\n").presence
    video = "Your reviewer recorded their screen, so you can watch the review." if submission.recording.attached?
    [ words[:opening], feedback, video, words[:next_step] ].compact.join("\n\n")
  end

  # The same for the review_result email in Loops, which has a button to the projects page. The feedback goes line by
  # line, because Loops doesn't promise to keep line breaks inside a variable. It also puts variables in as HTML, so a review that
  # mentions <title> would swallow the rest of the email. The subject can't be escaped, since it's shown as it is.
  def email_variables
    words = wording(maker: submission.user.public_name, project: submission.name, projects_page: "your projects page")
    feedback = details["feedback"].to_s.lines.map(&:strip).compact_blank.presence || [ "No notes this time." ]
    escape = ->(text) { ERB::Util.html_escape(text).to_str }
    { subject: words[:subject].delete("<>"), opening: escape.(words[:opening]), feedback: feedback.map { |line| { text: escape.(line) } }, nextStep: escape.(words[:next_step]) }
  end

  def dm_sending? = sending?(:dm)
  def email_sending? = sending?(:email)

  def deliver_dm!
    deliver(:dm, SlackBot::Error) do
      SlackBot.dm(submission.user.slack_id, dm_text, video: (submission.recording if submission.recording.attached?))
    end
  end

  def deliver_email!
    deliver(:email, Loops::Error) do
      raise Loops::Error, "They have no email address" if submission.user.email.blank?
      Loops.deliver(:review_result, to: submission.user.email, key: "review-#{id}", **email_variables)
    end
  end

  private

  def wording(maker:, project:, projects_page:)
    case action
    when "approved"
      { subject: "#{project} passed its ship review!",
        opening: "Hey #{maker}! #{project} passed its ship review.",
        next_step: "Next up is a fraud review, where we double-check the hours. That can take 3 to 5 working days, but we're trying to be faster. " \
          "Once it's through, we send your #{submission.plan_info.name} plan. You don't need to do anything." }
    when "sent_back"
      { subject: "#{project} needs a few changes",
        opening: "Hey #{maker}! A reviewer looked at #{project}, and it needs some changes first.",
        next_step: "Fix that, then ship it again from #{projects_page}." }
    when "rejected_for_good"
      { subject: "Your review for #{project}",
        opening: "Hey #{maker}. A reviewer looked at #{project} and rejected it, so it can't be changed or shipped again.",
        next_step: "You can also read this on #{projects_page}." }
    end
  end

  def sending?(kind) = self["#{kind}_sent_at"].nil? && self["#{kind}_started_at"].present? && self["#{kind}_started_at"] > SENDING_TAKES.ago

  # Sends a DM or email at most once, even if two jobs try. Problems are kept so reviewers can see them and try again.
  def deliver(kind, expected_error)
    mine = ReviewEvent.with_dm.where(id: id, "#{kind}_sent_at": nil).where("#{kind}_started_at IS NULL OR #{kind}_started_at < ?", SENDING_TAKES.ago)
      .update_all("#{kind}_started_at": Time.current, "#{kind}_error": nil)
    return if mine.zero?
    reload
    begin
      yield
    rescue expected_error => error
      update!("#{kind}_started_at": nil, "#{kind}_error": error.message.truncate(250))
    rescue StandardError
      update!("#{kind}_started_at": nil, "#{kind}_error": "Something went wrong on our side")
      raise
    else
      update!("#{kind}_sent_at": Time.current)
    end
  end
end
