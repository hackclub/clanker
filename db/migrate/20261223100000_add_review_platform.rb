# Each ship becomes its own submission, so a project that's sent back and shipped again keeps its history.
class AddReviewPlatform < ActiveRecord::Migration[8.1]
  def up
    add_column :users, :reviewer, :boolean, default: false, null: false
    add_column :users, :review_notes, :text
    add_column :projects, :review_notes, :text
    add_column :projects, :rejected_for_good_at, :datetime

    create_table :submissions do |t|
      t.references :project, null: false, foreign_key: true
      # What was shipped, as it was at that moment.
      t.string :name, null: false
      t.text :description
      t.string :repo_url
      t.string :playable_url
      t.string :plan, null: false
      t.integer :tracked_seconds, default: 0, null: false
      t.string :hackatime_projects, default: [], null: false, array: true

      t.string :status, default: "pending", null: false
      t.decimal :approved_hours, precision: 7, scale: 2
      t.text :feedback
      t.text :analysis
      t.integer :checked_items, default: [], null: false, array: true
      t.references :reviewed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :reviewed_at

      t.references :escalated_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :escalated_at
      t.text :escalation_note

      t.references :claimed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :claimed_at
      t.datetime :claim_heartbeat_at

      t.references :paid_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :paid_at
      t.text :payment_note
      t.text :justification

      t.timestamps
      t.index [ :status, :created_at ]
      t.index :project_id, unique: true, where: "status = 'pending'", name: "index_submissions_one_pending_per_project"
    end

    create_table :review_events do |t|
      t.references :submission, null: false, foreign_key: true
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :action, null: false
      t.jsonb :details, default: {}, null: false
      t.datetime :created_at, null: false
    end

    # Everything already shipped gets a submission. An approval's note was only ever for the
    # justification, so it becomes the analysis, not feedback the maker can see.
    execute <<~SQL
      INSERT INTO submissions (project_id, name, description, repo_url, playable_url, plan, tracked_seconds,
        hackatime_projects, status, approved_hours, analysis, reviewed_by_id, reviewed_at, paid_at, created_at, updated_at)
      SELECT id, COALESCE(name, ''), description, repo_url, playable_url, plan, COALESCE(tracked_seconds, 0),
        hackatime_projects,
        CASE WHEN approved_at IS NULL THEN 'pending' ELSE 'approved' END,
        CASE WHEN approved_at IS NULL THEN NULL ELSE FLOOR(COALESCE(tracked_seconds, 0) / 360.0) / 10 END,
        CASE WHEN approved_at IS NULL THEN NULL ELSE review_note END,
        CASE WHEN approved_at IS NULL THEN NULL ELSE reviewed_by_id END,
        approved_at, fulfilled_at, shipped_at, NOW()
      FROM projects WHERE shipped_at IS NOT NULL
    SQL
  end

  def down
    drop_table :review_events
    drop_table :submissions
    remove_column :projects, :rejected_for_good_at
    remove_column :projects, :review_notes
    remove_column :users, :review_notes
    remove_column :users, :reviewer
  end
end
