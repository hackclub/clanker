class AddEmailsToReviewEvents < ActiveRecord::Migration[8.1]
  def change
    # What became of the email each verdict sends next to its DM.
    add_column :review_events, :email_started_at, :datetime
    add_column :review_events, :email_sent_at, :datetime
    add_column :review_events, :email_error, :string
  end
end
