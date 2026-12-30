class AddWorkDaysToProjects < ActiveRecord::Migration[8.1]
  def change
    # Seconds worked per day, in the maker's own time zone: { "2026-12-30" => 5400 }. For their streak.
    add_column :projects, :work_days, :jsonb, default: {}, null: false
  end
end
