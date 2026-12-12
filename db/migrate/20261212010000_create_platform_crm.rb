class CreatePlatformCrm < ActiveRecord::Migration[8.1]
  def change
    create_table :platform_prospects do |t|
      t.string :name, null: false
      t.string :legal_name, :cuit, :website, :industry, :province, :locality, :address, :instagram, :linkedin
      t.string :contact_name, :contact_role, :email, :phone, :whatsapp, :preferred_channel
      t.integer :vehicle_count, :daily_deliveries, :admin_count, :driver_count, :planning_minutes
      t.string :fleet_type, :current_software, :planning_method, :delivery_control_method, :recurrence_frequency
      t.boolean :uses_excel, :uses_whatsapp, :uses_paper, :recurring_deliveries, :interested_in_demo
      t.text :operational_problems
      t.string :source, :source_url, :verification_status, :next_action, :currency
      t.string :priority, default: "normal", null: false
      t.string :status, default: "new", null: false
      t.text :public_evidence, :loss_reason, :notes, :declared_fleet_text
      t.date :verified_on, :first_contact_on, :demo_on, :pilot_started_on
      t.datetime :last_contact_at, :last_interaction_at, :next_action_at
      t.decimal :proposed_monthly_price, precision: 12, scale: 2
      t.string :public_email, :public_email_source, :contact_permission, :permission_source, :communication_preferences
      t.date :public_email_verified_on, :permission_on, :unsubscribed_on
      t.boolean :do_not_contact, default: false, null: false
      t.integer :bounced_emails, default: 0, null: false
      t.string :unsubscribe_reason
      t.boolean :archived, default: false, null: false
      t.references :company, foreign_key: true, index: { unique: true }
      t.boolean :confirmed_sale, default: false, null: false
      t.string :normalized_name, null: false
      t.string :corporate_domain
      t.integer :score, default: 0, null: false
      t.integer :known_criteria, default: 0, null: false
      t.timestamps
    end
    add_index :platform_prospects, :cuit, unique: true, where: "cuit IS NOT NULL AND cuit <> ''"
    add_index :platform_prospects, :email
    add_index :platform_prospects, :phone
    add_index :platform_prospects, :corporate_domain
    add_index :platform_prospects, [ :normalized_name, :locality ]
    add_index :platform_prospects, [ :status, :next_action_at ]
    add_index :platform_prospects, [ :archived, :score ]

    create_table :platform_prospect_activities do |t|
      t.references :platform_prospect, null: false, foreign_key: true
      t.references :platform_admin, null: false, foreign_key: true
      t.string :kind, null: false
      t.text :description, null: false
      t.text :result
      t.datetime :occurred_at, null: false
      t.string :from_status, :to_status
      t.timestamps
    end
    add_index :platform_prospect_activities, [ :platform_prospect_id, :occurred_at ]
    add_index :platform_prospect_activities, [ :kind, :occurred_at ]

    create_table :platform_prospect_imports do |t|
      t.references :platform_admin, null: false, foreign_key: true
      t.string :filename, :state, null: false
      t.string :sha256, null: false
      t.jsonb :headers, default: [], null: false
      t.jsonb :mapping, default: {}, null: false
      t.jsonb :summary, default: {}, null: false
      t.timestamps
    end
    add_index :platform_prospect_imports, :sha256, unique: true
    create_table :platform_prospect_import_rows do |t|
      t.references :platform_prospect_import, null: false, foreign_key: true, index: { name: "index_platform_crm_import_rows_on_import_id" }
      t.references :platform_prospect, foreign_key: true
      t.integer :number, null: false
      t.jsonb :cells, default: [], null: false
      t.jsonb :data, default: {}, null: false
      t.string :state, default: "pending", null: false
      t.text :issue
      t.timestamps
    end
    add_index :platform_prospect_import_rows, [ :platform_prospect_import_id, :number ], unique: true, name: "index_platform_crm_import_rows_on_number"
  end
end
