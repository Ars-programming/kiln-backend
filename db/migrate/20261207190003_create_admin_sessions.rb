class CreateAdminSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :admin_sessions do |t|
      t.references :admin_user, null: false, foreign_key: { on_delete: :cascade }
      t.string :token_digest, null: false, limit: 64
      t.datetime :expires_at, null: false
      t.datetime :last_used_at
      t.string :ip_address, limit: 45
      t.string :user_agent, limit: 500
      t.timestamps
    end

    add_index :admin_sessions, :token_digest, unique: true
    add_index :admin_sessions, :expires_at
  end
end
