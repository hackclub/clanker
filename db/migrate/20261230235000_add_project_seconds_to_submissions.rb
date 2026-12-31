class AddProjectSecondsToSubmissions < ActiveRecord::Migration[8.1]
  def change
    # How much of tracked_seconds came from each Hackatime project: { "robot" => 5400 }. For reviewers.
    add_column :submissions, :project_seconds, :jsonb, default: {}, null: false
  end
end
