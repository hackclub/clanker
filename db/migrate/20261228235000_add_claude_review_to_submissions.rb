# What Claude thinks of a ship, for the reviewers. It never decides anything by itself.
class AddClaudeReviewToSubmissions < ActiveRecord::Migration[8.1]
  def change
    change_table :submissions do |t|
      t.jsonb :claude_review, default: {}, null: false
      t.datetime :claude_reviewed_at
    end
  end
end
