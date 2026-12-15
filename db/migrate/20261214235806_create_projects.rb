class CreateProjects < ActiveRecord::Migration[8.1]
  def change
    create_table :projects do |t|
      t.references :user, null: false, foreign_key: true
      t.string :name
      t.text :description
      t.string :repo_url
      t.string :hackatime_project
      t.string :plan
      t.integer :baseline_seconds
      t.integer :tracked_seconds
      t.datetime :synced_at
      t.datetime :shipped_at

      t.timestamps
    end
  end
end
