class CreateWaterImportLocations < ActiveRecord::Migration[8.1]
  def change
    create_table :water_import_locations do |t|
      t.references :company, null: false, foreign_key: true
      t.references :water_workbook_v2_import, null: false, foreign_key: true, index: { name: "idx_water_import_locations_import" }
      t.references :customer, null: false, foreign_key: true
      t.references :confirmed_by, foreign_key: { to_table: :users }
      t.jsonb :address_snapshot, null: false, default: {}
      t.string :status, null: false, default: "pending"
      t.string :found_address
      t.decimal :latitude, precision: 10, scale: 7
      t.decimal :longitude, precision: 10, scale: 7
      t.datetime :confirmed_at
      t.timestamps
      t.index [ :water_workbook_v2_import_id, :customer_id ], unique: true, name: "idx_water_import_locations_unique"
      t.check_constraint "status IN ('pending', 'exact', 'review', 'not_found', 'error', 'stale', 'confirmed', 'protected')", name: "water_import_locations_valid_status"
    end
    add_foreign_key :water_import_locations, :customers, column: [ :company_id, :customer_id ], primary_key: [ :company_id, :id ], name: "fk_water_import_locations_customer_company"
    add_foreign_key :water_import_locations, :water_workbook_v2_imports, column: [ :company_id, :water_workbook_v2_import_id ], primary_key: [ :company_id, :id ], name: "fk_water_import_locations_import_company"
  end
end
