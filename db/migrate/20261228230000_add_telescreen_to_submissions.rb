# The Fraud Squad's check of the hours, done in Telescreen after a reviewer approves.
class AddTelescreenToSubmissions < ActiveRecord::Migration[8.1]
  def change
    change_table :submissions do |t|
      t.string :telescreen_id
      t.string :telescreen_state
      t.string :telescreen_result
      t.text :telescreen_note
      t.decimal :telescreen_deduction, precision: 7, scale: 2
      t.datetime :telescreen_reviewed_at
      t.string :telescreen_outcome
      t.text :telescreen_error
      t.datetime :telescreen_failed_at
    end
  end
end
