# The "Override Hours Spent Justification" for the Unified YSWS Database. Hack Club's payout rules want
# the reviewer's name and comments, the Hackatime user ID, and every Hackatime project with its dates.
class Justification
  REQUIRED_LINES = [ "Clanker review by", "Hackatime user ID:", "Hackatime projects:" ].freeze

  # The required lines an edited justification lost. Each needs something after it.
  def self.missing_lines(text)
    lines = text.lines.map(&:strip)
    REQUIRED_LINES.reject { |start| lines.any? { |line| line.start_with?(start) && line.delete_prefix(start).present? } }
  end

  def initialize(submission)
    @submission = submission
  end

  def to_s
    [ hours, review, hackatime, sign_off ].map { |lines| lines.compact.join("\n") }.join("\n\n")
  end

  private

  attr_reader :submission

  def hours
    approved = submission.approved_hours || submission.tracked_hours
    [ "This project was approved for #{number(approved)} hours.",
      "Hackatime tracked #{number(submission.tracked_hours)} hours#{", changed by the reviewers" if approved != submission.tracked_hours}.",
      ("Final check note: #{submission.payment_note}" if submission.payment_note.present?) ]
  end

  def review
    who = "Clanker review by #{person(submission.reviewed_by)}"
    who += " on #{day(submission.reviewed_at)}" if submission.reviewed_at
    submission.analysis.present? ? [ "#{who}:", submission.analysis.strip ] : [ "#{who} (no comments)." ]
  end

  def hackatime
    window = "#{Clanker::START_DATE.iso8601} to #{day(submission.created_at)}"
    projects = submission.hackatime_projects.map { |name| "#{name} (#{window})" }
    [ "Hackatime user ID: #{submission.user.hackatime_uid.presence || "not linked"}",
      "Hackatime projects: #{projects.join(", ").presence || "none linked"}" ]
  end

  def sign_off
    [ "Submitted by #{person(submission.user)} on #{day(submission.created_at)}.",
      ("Final check by #{person(submission.paid_by)} on #{day(submission.paid_at)}." if submission.paid_by) ]
  end

  def person(user)
    return "unknown" unless user
    user.slack_id.present? ? "#{user.full_name} (@/#{user.slack_id})" : user.full_name
  end

  def day(time) = time.to_date.iso8601
  def number(value) = value.to_d.to_s("F").delete_suffix(".0")
end
