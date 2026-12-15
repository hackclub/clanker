class AddReviewToProjects < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :admin, :boolean, default: false, null: false
    add_column :projects, :approved_at, :datetime
    add_column :projects, :fulfilled_at, :datetime
    add_column :projects, :review_note, :text
    add_reference :projects, :reviewed_by, foreign_key: { to_table: :users }
  end
end
