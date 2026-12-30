class AddRecordingsFraudCheckAndDms < ActiveRecord::Migration[8.1]
  def change
    # An approved submission is pending fraud until an admin clears it, and pending fulfillment until it's paid.
    add_column :submissions, :fraud_checked_at, :datetime
    add_reference :submissions, :fraud_checked_by, foreign_key: { to_table: :users, on_delete: :nullify }

    # The Slack DM each verdict sends, exactly as the reviewer confirmed it, and what became of it.
    add_column :review_events, :dm_text, :text
    add_column :review_events, :dm_started_at, :datetime
    add_column :review_events, :dm_sent_at, :datetime
    add_column :review_events, :dm_error, :string
  end
end
