# How the queue is doing and who has been reviewing.
class Admin::StatsController < ApplicationController
  before_action :require_reviewer!

  VERDICTS = %w[approved sent_back rejected_for_good].freeze

  def show
    @queue = { "Waiting" => Submission.queue.count, "Second review" => Submission.second_review.count,
               "Pending fraud" => Submission.fraud_pending.count, "Pending fulfillment" => Submission.unpaid.count, "Paid" => Submission.paid.count, "Sent back" => Submission.rejected.count }
    oldest = Submission.pending.minimum(:created_at)
    waits = Submission.where(reviewed_at: 30.days.ago..).pluck(:created_at, :reviewed_at).map { |shipped, reviewed| reviewed - shipped }.sort
    @times = { "Longest wait right now" => (Time.current - oldest if oldest), "Median, last 30 days" => median(waits),
               "Average, last 30 days" => (waits.sum / waits.size if waits.any?), "Longest, last 30 days" => waits.last }

    verdicts = ReviewEvent.where(action: VERDICTS)
    periods = { today: verdicts.where(created_at: Time.current.beginning_of_day..), week: verdicts.where(created_at: 7.days.ago..), all: verdicts }
    counts = periods.transform_values { |scope| scope.group(:user_id).count }
    names = User.where(id: counts[:all].keys.compact).index_by(&:id)
    @leaderboard = counts[:all].sort_by { |_, count| -count }.map do |id, count|
      [ names[id]&.display_name || "Someone", counts[:today].fetch(id, 0), counts[:week].fetch(id, 0), count ]
    end

    since = 13.days.ago.to_date
    shipped = Submission.where(created_at: since.beginning_of_day..).group("DATE(submissions.created_at)").count
    reviewed = verdicts.where(created_at: since.beginning_of_day..).group("DATE(review_events.created_at)").count
    @days = (since..Date.current).map { |day| [ day, shipped.fetch(day, 0), reviewed.fetch(day, 0) ] }.reverse
  end

  private

  def median(sorted)
    return if sorted.empty?
    (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2
  end
end
