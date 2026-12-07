class CreateAdminUsers < ActiveRecord::Migration[8.1]
  def change
    create_table :admin_users do |t|
      t.string :email, null: false, limit: 254
      t.string :password_digest, null: false
      t.string :name, null: false, limit: 100
      t.string :role, null: false, default: "admin", limit: 20
      t.timestamps
    end

    # Emails are stored lowercased by the model; the expression index enforces
    # case-insensitive uniqueness even for rows written outside the model.
    add_index :admin_users, "lower(email)", unique: true, name: "index_admin_users_on_lower_email"
    add_check_constraint :admin_users, "role IN ('admin', 'owner')", name: "admin_users_role_check"
  end
end
