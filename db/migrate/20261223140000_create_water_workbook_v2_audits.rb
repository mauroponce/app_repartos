class CreateWaterWorkbookV2Audits < ActiveRecord::Migration[8.1]
  def change
    create_table :water_workbook_v2_imports do |t|
      t.references :company, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.string :import_key, null: false
      t.string :content_digest, null: false
      t.string :review_digest, null: false
      t.date :reference_date, null: false
      t.integer :contract_version, null: false, default: 2
      t.jsonb :summary, null: false, default: {}
      t.datetime :confirmed_at, null: false
      t.timestamps
      t.index [ :company_id, :import_key ], unique: true
      t.index [ :company_id, :id ], unique: true
    end

    create_table :water_workbook_v2_openings do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.references :water_workbook_v2_import, null: false, foreign_key: true, index: { name: "index_water_v2_openings_on_import" }
      t.references :returnable_container_type, foreign_key: true, index: { name: "index_water_v2_openings_on_type" }
      t.string :kind, null: false
      t.decimal :amount, precision: 12, scale: 2
      t.integer :quantity
      t.timestamps
      t.index [ :company_id, :customer_id ], unique: true, where: "kind = 'account'", name: "index_water_v2_openings_account_unique"
      t.index [ :company_id, :customer_id, :returnable_container_type_id ], unique: true, where: "kind = 'container'", name: "index_water_v2_openings_container_unique"
      t.check_constraint "(kind = 'account' AND amount IS NOT NULL AND quantity IS NULL AND returnable_container_type_id IS NULL) OR (kind = 'container' AND amount IS NULL AND quantity IS NOT NULL AND quantity >= 0 AND returnable_container_type_id IS NOT NULL)", name: "water_v2_openings_valid_values"
    end
    add_foreign_key :water_workbook_v2_openings, :customers, column: [ :company_id, :customer_id ], primary_key: [ :company_id, :id ], name: "fk_water_v2_openings_customer_company"
    add_foreign_key :water_workbook_v2_openings, :returnable_container_types, column: [ :company_id, :returnable_container_type_id ], primary_key: [ :company_id, :id ], name: "fk_water_v2_openings_type_company"
    add_foreign_key :water_workbook_v2_openings, :water_workbook_v2_imports, column: [ :company_id, :water_workbook_v2_import_id ], primary_key: [ :company_id, :id ], name: "fk_water_v2_openings_import_company"
  end
end
