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

ActiveRecord::Schema[8.1].define(version: 2026_12_07_190004) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "admin_sessions", force: :cascade do |t|
    t.bigint "admin_user_id", null: false
    t.string "token_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "last_used_at"
    t.string "ip_address", limit: 45
    t.string "user_agent", limit: 500
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["admin_user_id"], name: "index_admin_sessions_on_admin_user_id"
    t.index ["expires_at"], name: "index_admin_sessions_on_expires_at"
    t.index ["token_digest"], name: "index_admin_sessions_on_token_digest", unique: true
  end

  create_table "admin_users", force: :cascade do |t|
    t.string "email", limit: 254, null: false
    t.string "password_digest", null: false
    t.string "name", limit: 100, null: false
    t.string "role", limit: 20, default: "admin", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower((email)::text)", name: "index_admin_users_on_lower_email", unique: true
    t.check_constraint "role::text = ANY (ARRAY['admin'::character varying, 'owner'::character varying]::text[])", name: "admin_users_role_check"
  end

  create_table "inquiries", force: :cascade do |t|
    t.string "name", limit: 100, null: false
    t.string "email", limit: 254, null: false
    t.string "phone", limit: 30
    t.string "company", limit: 150
    t.string "service", limit: 50
    t.string "budget", limit: 50
    t.text "message", null: false
    t.string "status", limit: 20, default: "pending", null: false
    t.string "ip_address", limit: 45
    t.string "user_agent", limit: 500
    t.datetime "read_at"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_inquiries_on_created_at"
    t.index ["email"], name: "index_inquiries_on_email"
    t.index ["status"], name: "index_inquiries_on_status"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'read'::character varying, 'archived'::character varying]::text[])", name: "inquiries_status_check"
  end

  add_foreign_key "admin_sessions", "admin_users", on_delete: :cascade, deferrable: :deferred
end
