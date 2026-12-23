# What Hack Club's YSWS submission guidelines need for every approved project.
class FollowSubmissionGuidelines < ActiveRecord::Migration[8.1]
  def up
    add_column :projects, :ai_seconds, :integer
    # AI coding started counting for a third. Projects shipped before that still get their plan by tracked hours.
    add_column :projects, :plan_by_tracked_hours, :boolean, default: false, null: false
    execute "UPDATE projects SET plan_by_tracked_hours = TRUE WHERE shipped_at IS NOT NULL OR review_note IS NOT NULL"

    change_table :submissions do |t|
      t.integer :ai_seconds
      t.jsonb :work_dates, default: {}, null: false
      t.text :technical_features
      t.text :hours_reason
      t.text :duplicate_reason
      t.text :age_reason
      t.text :approved_elsewhere
    end
  end

  def down
    remove_columns :projects, :ai_seconds, :plan_by_tracked_hours
    remove_columns :submissions, :ai_seconds, :work_dates, :technical_features, :hours_reason, :duplicate_reason, :age_reason, :approved_elsewhere
  end
end
