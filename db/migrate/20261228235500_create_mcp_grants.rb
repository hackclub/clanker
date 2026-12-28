# Which admins connected Claude to their account. Codes and tokens are only kept as digests.
class CreateMcpGrants < ActiveRecord::Migration[8.1]
  def change
    create_table :mcp_grants do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.integer :session_epoch, null: false
      t.string :client_id, null: false
      t.string :redirect_uri, null: false
      t.string :code_challenge, null: false
      t.string :code_digest, null: false, index: { unique: true }
      t.string :access_digest, index: { unique: true }
      t.datetime :access_expires_at
      t.string :refresh_digest, index: { unique: true }
      t.string :old_refresh_digest, index: true
      t.datetime :refreshed_at
      t.timestamps
    end
  end
end
