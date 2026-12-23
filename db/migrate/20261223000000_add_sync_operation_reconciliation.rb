class AddSyncOperationReconciliation < ActiveRecord::Migration[8.1]
  def change
    add_reference :sync_operations, :resolved_by, foreign_key: { to_table: :users }
    add_reference :sync_operations, :confirmed_operation, foreign_key: { to_table: :sync_operations }
    add_column :sync_operations, :resolved_at, :datetime
    add_column :sync_operations, :resolution_reason, :text
    add_column :sync_operations, :resolution_decision, :string

    create_table :sync_operation_evidences do |t|
      t.references :sync_operation, null: false, foreign_key: true
      t.references :company, null: false, foreign_key: true
      t.uuid :evidence_uuid, null: false
      t.string :kind, null: false
      t.timestamps
      t.index [ :company_id, :evidence_uuid ], unique: true
    end
  end
end
