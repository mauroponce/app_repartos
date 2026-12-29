class CreateCustomerMemory < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :support_summary, :text

    create_table :company_contacts do |t|
      t.references :company, null: false, foreign_key: true
      t.references :user, foreign_key: true
      t.string :name, null: false
      t.string :role
      t.string :phone
      t.string :normalized_phone
      t.string :email
      t.boolean :primary, default: false, null: false
      t.timestamps
    end
    add_index :company_contacts, :normalized_phone
    add_index :company_contacts, :email
    add_index :company_contacts, [:company_id, :user_id], unique: true, where: "user_id IS NOT NULL"

    create_table :support_cases do |t|
      t.references :company, null: false, foreign_key: true
      t.references :company_contact, foreign_key: true
      t.references :related_case, foreign_key: { to_table: :support_cases }
      t.string :title, null: false
      t.text :description
      t.string :kind, default: "incident", null: false
      t.string :origin, default: "internal", null: false
      t.string :priority, default: "normal", null: false
      t.string :status, default: "pending", null: false
      t.string :scope, default: "company", null: false
      t.string :product_area
      t.string :request_key
      t.datetime :opened_at, null: false
      t.datetime :last_activity_at, null: false
      t.datetime :resolved_at
      t.references :assignee, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :support_cases, [:company_id, :request_key], unique: true, where: "request_key IS NOT NULL"
    add_index :support_cases, [:company_id, :status, :last_activity_at]

    create_table :support_case_events do |t|
      t.references :support_case, null: false, foreign_key: true
      t.references :company, null: false, foreign_key: true
      t.datetime :occurred_at, null: false
      t.string :kind, null: false
      t.string :actor, null: false
      t.references :user, foreign_key: true
      t.text :content, null: false
      t.jsonb :metadata, default: {}, null: false
      t.string :reference
      t.string :operation_id
      t.timestamps
    end
    add_index :support_case_events, [:support_case_id, :operation_id], unique: true, where: "operation_id IS NOT NULL"
    add_index :support_case_events, [:company_id, :occurred_at]
  end
end
