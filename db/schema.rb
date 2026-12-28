# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_28_235500) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "mcp_grants", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.integer "session_epoch", null: false
    t.string "client_id", null: false
    t.string "redirect_uri", null: false
    t.string "code_challenge", null: false
    t.string "code_digest", null: false
    t.string "access_digest"
    t.datetime "access_expires_at"
    t.string "refresh_digest"
    t.string "old_refresh_digest"
    t.datetime "refreshed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["access_digest"], name: "index_mcp_grants_on_access_digest", unique: true
    t.index ["code_digest"], name: "index_mcp_grants_on_code_digest", unique: true
    t.index ["old_refresh_digest"], name: "index_mcp_grants_on_old_refresh_digest"
    t.index ["refresh_digest"], name: "index_mcp_grants_on_refresh_digest", unique: true
    t.index ["user_id"], name: "index_mcp_grants_on_user_id"
  end

  create_table "projects", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "name"
    t.text "description"
    t.string "repo_url"
    t.string "plan"
    t.integer "tracked_seconds"
    t.datetime "synced_at"
    t.datetime "shipped_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "playable_url"
    t.datetime "approved_at"
    t.datetime "fulfilled_at"
    t.text "review_note"
    t.bigint "reviewed_by_id"
    t.string "hackatime_projects", default: [], null: false, array: true
    t.integer "nps_score"
    t.text "doing_well"
    t.text "improve"
    t.text "heard_from"
    t.text "review_notes"
    t.datetime "rejected_for_good_at"
    t.boolean "three_hour_deal", default: false, null: false
    t.integer "ai_seconds"
    t.boolean "plan_by_tracked_hours", default: false, null: false
    t.index ["reviewed_by_id"], name: "index_projects_on_reviewed_by_id"
    t.index ["user_id"], name: "index_projects_on_user_id"
  end

  create_table "review_events", force: :cascade do |t|
    t.bigint "submission_id", null: false
    t.bigint "user_id"
    t.string "action", null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["submission_id"], name: "index_review_events_on_submission_id"
    t.index ["user_id"], name: "index_review_events_on_user_id"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "submissions", force: :cascade do |t|
    t.bigint "project_id", null: false
    t.string "name", null: false
    t.text "description"
    t.string "repo_url"
    t.string "playable_url"
    t.string "plan", null: false
    t.integer "tracked_seconds", default: 0, null: false
    t.string "hackatime_projects", default: [], null: false, array: true
    t.string "status", default: "pending", null: false
    t.decimal "approved_hours", precision: 7, scale: 2
    t.text "feedback"
    t.text "analysis"
    t.integer "checked_items", default: [], null: false, array: true
    t.bigint "reviewed_by_id"
    t.datetime "reviewed_at"
    t.bigint "escalated_by_id"
    t.datetime "escalated_at"
    t.text "escalation_note"
    t.bigint "claimed_by_id"
    t.datetime "claimed_at"
    t.datetime "claim_heartbeat_at"
    t.bigint "paid_by_id"
    t.datetime "paid_at"
    t.text "payment_note"
    t.text "justification"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "ai_seconds"
    t.jsonb "work_dates", default: {}, null: false
    t.text "technical_features"
    t.text "hours_reason"
    t.text "duplicate_reason"
    t.text "age_reason"
    t.text "approved_elsewhere"
    t.string "telescreen_id"
    t.string "telescreen_state"
    t.string "telescreen_result"
    t.text "telescreen_note"
    t.decimal "telescreen_deduction", precision: 7, scale: 2
    t.datetime "telescreen_reviewed_at"
    t.string "telescreen_outcome"
    t.text "telescreen_error"
    t.datetime "telescreen_failed_at"
    t.jsonb "claude_review", default: {}, null: false
    t.datetime "claude_reviewed_at"
    t.index ["claimed_by_id"], name: "index_submissions_on_claimed_by_id"
    t.index ["escalated_by_id"], name: "index_submissions_on_escalated_by_id"
    t.index ["paid_by_id"], name: "index_submissions_on_paid_by_id"
    t.index ["project_id"], name: "index_submissions_on_project_id"
    t.index ["project_id"], name: "index_submissions_one_pending_per_project", unique: true, where: "((status)::text = 'pending'::text)"
    t.index ["reviewed_by_id"], name: "index_submissions_on_reviewed_by_id"
    t.index ["status", "created_at"], name: "index_submissions_on_status_and_created_at"
  end

  create_table "users", force: :cascade do |t|
    t.string "hca_id"
    t.string "email"
    t.string "name"
    t.string "slack_id"
    t.string "hackatime_uid"
    t.text "hackatime_token"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "first_name"
    t.string "last_name"
    t.text "birthday"
    t.text "address_line1"
    t.text "address_line2"
    t.text "city"
    t.text "state"
    t.text "postal_code"
    t.text "country"
    t.string "verification_status"
    t.boolean "ysws_eligible"
    t.string "hackatime_trust_level"
    t.text "hca_token"
    t.boolean "admin", default: false, null: false
    t.jsonb "welcome_survey", default: {}, null: false
    t.integer "session_epoch", default: 0, null: false
    t.boolean "reviewer", default: false, null: false
    t.text "review_notes"
    t.index ["hackatime_uid"], name: "index_users_on_hackatime_uid", unique: true, where: "((hackatime_uid IS NOT NULL) AND ((hackatime_uid)::text <> ''::text))"
    t.index ["hca_id"], name: "index_users_on_hca_id", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "mcp_grants", "users", on_delete: :cascade
  add_foreign_key "projects", "users"
  add_foreign_key "projects", "users", column: "reviewed_by_id"
  add_foreign_key "review_events", "submissions"
  add_foreign_key "review_events", "users", on_delete: :nullify
  add_foreign_key "submissions", "projects"
  add_foreign_key "submissions", "users", column: "claimed_by_id", on_delete: :nullify
  add_foreign_key "submissions", "users", column: "escalated_by_id", on_delete: :nullify
  add_foreign_key "submissions", "users", column: "paid_by_id", on_delete: :nullify
  add_foreign_key "submissions", "users", column: "reviewed_by_id", on_delete: :nullify
end
