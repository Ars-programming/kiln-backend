# The app's database role is not a PostgreSQL superuser, so Rails cannot
# disable foreign-key triggers while loading test fixtures. A DEFERRABLE
# INITIALLY DEFERRED key is still enforced, just at transaction commit.
class MakeAdminSessionsForeignKeyDeferrable < ActiveRecord::Migration[8.1]
  def up
    remove_foreign_key :admin_sessions, :admin_users
    add_foreign_key :admin_sessions, :admin_users, on_delete: :cascade, deferrable: :deferred
  end

  def down
    remove_foreign_key :admin_sessions, :admin_users
    add_foreign_key :admin_sessions, :admin_users, on_delete: :cascade
  end
end
