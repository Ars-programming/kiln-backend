class CreateInquiries < ActiveRecord::Migration[8.1]
  def change
    create_table :inquiries do |t|
      t.string :name, null: false, limit: 100
      t.string :email, null: false, limit: 254
      t.string :phone, limit: 30
      t.string :company, limit: 150
      t.string :service, limit: 50
      t.string :budget, limit: 50
      t.text :message, null: false
      t.string :status, null: false, default: "pending", limit: 20
      t.string :ip_address, limit: 45
      t.string :user_agent, limit: 500
      t.datetime :read_at
      t.datetime :archived_at
      t.timestamps
    end

    add_index :inquiries, :status
    add_index :inquiries, :created_at
    add_index :inquiries, :email
    add_check_constraint :inquiries, "status IN ('pending', 'read', 'archived')", name: "inquiries_status_check"
  end
end
