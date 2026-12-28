# The "Override Hours Spent Justification" for the Unified YSWS Database. It replaces the separate
# justification fields there, so it has to hold everything Hack Club's submission guidelines ask for.
class Justification
  REQUIRED_LINES = [ "Clanker review by", "Specific technical features:", "Hackatime user ID:", "Hackatime projects:" ].freeze

  # The required lines an edited justification lost. Each needs something after it.
  def self.missing_lines(text)
    lines = text.lines.map(&:strip)
    REQUIRED_LINES.reject { |start| lines.any? { |line| line.start_with?(start) && line.delete_prefix(start).present? } }
  end

  def initialize(submission)
    @submission = submission
  end

  def to_s
    [ hours, features, hackatime, exceptions, review, sign_off ].map { |lines| lines.compact.join("\n") }.compact_blank.join("\n\n")
  end

  private

  attr_reader :submission

  def approved = submission.paid? ? submission.approved_hours : submission.payable_hours

  def hours
    ai = ", including #{number(submission.ai_hours)} hours of AI coding" if submission.ai_seconds.to_i.positive?
    [ "This project was approved for #{number(approved)} hours.",
      "Hackatime tracked #{number(submission.tracked_hours)} hours#{ai}.",
      change,
      ("Hack Club's Fraud Squad took off #{number(submission.telescreen_deduction)} hours." if submission.telescreen_deduction),
      ("Final check note: #{submission.payment_note}" if submission.payment_note.present?) ]
  end

  def change
    tracked = submission.tracked_hours
    reason = submission.hours_reason.to_s.squish.presence
    if approved < tracked
      ai = "AI coding time counts for at most a third." if submission.ai_seconds.to_i.positive?
      [ "Deflation justification: Deflated from #{number(tracked)}h to #{number(approved)}h.", ai, reason ].compact.join(" ")
    elsif reason
      "Hours justification: #{reason}"
    end
  end

  def features = [ "Specific technical features: #{submission.technical_features.to_s.squish}" ]

  def hackatime
    [ "Hackatime user ID: #{submission.user.hackatime_uid.presence || "not linked"}",
      "Hackatime projects: #{submission.hackatime_projects.map { |name| "#{name} #{dates(name)}" }.join(", ").presence || "none linked"}" ]
  end

  # The first and last day they really worked on it, if Hackatime told us.
  def dates(name)
    worked = submission.work_dates[name]
    return worked.map { |date| us_date(Date.iso8601(date)) }.join("-") if worked.present?
    "#{us_date(Clanker::START_DATE)}-#{us_date(submission.created_at.to_date)} (the period counted; exact dates weren't available)"
  end

  def exceptions
    [ ("Approved elsewhere: #{submission.approved_elsewhere}" if submission.approved_elsewhere.present?),
      ("Duplicate justification: #{submission.duplicate_reason.squish}" if submission.duplicate_reason.present?),
      ("Age justification: #{submission.age_reason.squish}" if submission.age_reason.present?) ]
  end

  def review
    who = "Clanker review by #{person(submission.reviewed_by)}"
    who += " on #{day(submission.reviewed_at)}" if submission.reviewed_at
    submission.analysis.present? ? [ "#{who}:", submission.analysis.strip ] : [ "#{who} (no comments)." ]
  end

  def sign_off
    [ "Submitted by #{person(submission.user)} on #{day(submission.created_at)}.",
      telescreen,
      ("Final check by #{person(submission.paid_by)} on #{day(submission.paid_at)}." if submission.paid_by) ]
  end

  def telescreen
    done = "(Telescreen project #{submission.telescreen_id})"
    case submission.telescreen_result
    when "pass", "pass_with_deduction" then "Passed fraud review by Hack Club's Fraud Squad#{" on #{day(submission.telescreen_reviewed_at)}" if submission.telescreen_reviewed_at} #{done}."
    when "could_not_review" then "The Fraud Squad couldn't review this #{done}, so it was checked in the final check instead."
    end
  end

  def person(user)
    return "unknown" unless user
    user.slack_id.present? ? "#{user.full_name} (@/#{user.slack_id})" : user.full_name
  end

  def day(time) = time.to_date.iso8601
  def us_date(date) = date.strftime("%-m/%-d/%Y")
  def number(value) = value.to_d.to_s("F").delete_suffix(".0")
end
