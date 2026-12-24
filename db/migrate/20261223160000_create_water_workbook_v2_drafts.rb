class CreateWaterWorkbookV2Drafts < ActiveRecord::Migration[8.1]
  def change
    create_table :water_workbook_v2_drafts do |t|
      t.references :company, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.references :water_workbook_v2_import, foreign_key: true, index: { name: "index_water_v2_drafts_on_import" }
      t.uuid :import_key, null: false
      t.string :file_digest, null: false
      t.integer :contract_version, null: false, default: 2
      t.string :status, null: false, default: "review"
      t.date :reference_date, null: false
      t.text :approval_reference
      t.string :review_digest
      t.datetime :expires_at, null: false
      t.timestamps
      t.index [ :company_id, :import_key ], unique: true
      t.index :expires_at
      t.check_constraint "status IN ('review', 'completed')", name: "water_v2_drafts_valid_status"
      t.check_constraint "contract_version = 2", name: "water_v2_drafts_valid_version"
    end
  end
end
