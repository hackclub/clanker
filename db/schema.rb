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

ActiveRecord::Schema[8.1].define(version: 2026_12_22_000000) do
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

  create_table "ari_deliveries", force: :cascade do |t|
    t.string "delivery_id", null: false
    t.string "event", null: false
    t.bigint "project_id", null: false
    t.datetime "created_at", null: false
    t.index ["delivery_id"], name: "index_ari_deliveries_on_delivery_id", unique: true
    t.index ["project_id"], name: "index_ari_deliveries_on_project_id"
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
    t.string "ari_id"
    t.datetime "ari_sent_at"
    t.text "ari_error"
    t.jsonb "ari_review", default: {}, null: false
    t.integer "approved_seconds"
    t.index ["reviewed_by_id"], name: "index_projects_on_reviewed_by_id"
    t.index ["user_id"], name: "index_projects_on_user_id"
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
    t.index ["hackatime_uid"], name: "index_users_on_hackatime_uid", unique: true, where: "((hackatime_uid IS NOT NULL) AND ((hackatime_uid)::text <> ''::text))"
    t.index ["hca_id"], name: "index_users_on_hca_id", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "ari_deliveries", "projects", on_delete: :cascade
  add_foreign_key "projects", "users"
  add_foreign_key "projects", "users", column: "reviewed_by_id"
end
