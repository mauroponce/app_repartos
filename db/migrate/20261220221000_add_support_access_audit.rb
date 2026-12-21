class AddSupportAccessAudit < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :support_allowed_until, :datetime
    add_reference :companies, :support_authorized_by, foreign_key: { to_table: :users }

    create_table :support_accesses do |t|
      t.references :company, null: false, foreign_key: true
      t.references :super_admin, null: false, foreign_key: { to_table: :users }
      t.references :represented_user, null: false, foreign_key: { to_table: :users }
      t.string :reason, null: false
      t.datetime :started_at, null: false
      t.datetime :ended_at
      t.timestamps
    end

    create_table :support_actions do |t|
      t.references :support_access, null: false, foreign_key: true
      t.string :http_method, null: false
      t.string :path, null: false
      t.string :controller_action, null: false
      t.jsonb :record_ids, default: {}, null: false
      t.integer :response_status, null: false
      t.timestamps
    end
  end
end
