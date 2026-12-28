# One line of a submission's history: who did what, and when. Never edited.
class ReviewEvent < ApplicationRecord
  ACTIONS = %w[approved sent_back rejected_for_good escalated returned_to_queue paid note_updated
    telescreen_sent telescreen_result telescreen_reopened claude_reviewed].freeze

  belongs_to :submission
  belongs_to :user, optional: true
  validates :action, inclusion: { in: ACTIONS }
end
