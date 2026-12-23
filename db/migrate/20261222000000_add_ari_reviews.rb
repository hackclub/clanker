class AddAriReviews < ActiveRecord::Migration[8.1]
  def change
    change_table :projects do |t|
      t.string :ari_id             # Ari's ID for the ship it is reviewing (or last reviewed)
      t.datetime :ari_sent_at
      t.text :ari_error            # why the last send didn't work, shown to admins
      t.jsonb :ari_review, default: {}, null: false
      t.integer :approved_seconds  # the time Ari's reviewer settled on
    end

    # Webhooks already handled, so Ari's retries aren't applied twice.
    create_table :ari_deliveries do |t|
      t.string :delivery_id, null: false, index: { unique: true }
      t.string :event, null: false
      t.references :project, null: false, foreign_key: { on_delete: :cascade }
      t.datetime :created_at, null: false
    end
  end
end
