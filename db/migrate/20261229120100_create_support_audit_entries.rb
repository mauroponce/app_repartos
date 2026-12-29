class CreateSupportAuditEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :support_audit_entries do |t|
      t.references :company, null: false, foreign_key: true
      t.references :user, foreign_key: true
      t.string :actor, null: false
      t.string :action, null: false
      t.string :record_type, null: false
      t.bigint :record_id, null: false
      t.jsonb :changeset, default: {}, null: false
      t.datetime :created_at, null: false
    end
    add_index :support_audit_entries, [:company_id, :created_at]
  end
end
