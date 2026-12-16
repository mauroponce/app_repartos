class CreateCustomerImports < ActiveRecord::Migration[8.1]
  def change
    create_table :customer_imports do |t|
      t.references :company, null: false, foreign_key: true
      t.references :uploaded_by, null: false, foreign_key: { to_table: :users }
      t.string :status, null: false, default: "pending"
      t.integer :total_rows, null: false, default: 0
      t.integer :processed_rows, null: false, default: 0
      t.integer :confirmed_count, null: false, default: 0
      t.integer :needs_review_count, null: false, default: 0
      t.integer :unlocated_count, null: false, default: 0
      t.text :error_message
      t.datetime :completed_at

      t.timestamps
    end

    add_index :customer_imports, [ :company_id, :created_at ]
    add_check_constraint :customer_imports,
      "status IN ('pending', 'normalizing', 'geocoding', 'ready_for_review', 'committing', 'completed', 'failed')",
      name: "customer_imports_valid_status"

    create_table :customer_import_rows do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer_import, null: false, foreign_key: true
      t.references :customer, foreign_key: true
      t.integer :row_number, null: false
      t.jsonb :raw_data, null: false, default: {}

      t.string :normalized_name
      t.string :normalized_code
      t.string :normalized_phone
      t.string :normalized_street
      t.string :normalized_street_number
      t.string :normalized_address_details
      t.references :locality, foreign_key: true

      t.decimal :latitude, precision: 10, scale: 7
      t.decimal :longitude, precision: 10, scale: 7
      t.string :location_status, null: false, default: "unlocated"
      t.boolean :manually_confirmed, null: false, default: false
      t.string :gemini_notes
      t.string :geocode_notes
      t.boolean :excluded, null: false, default: false

      t.timestamps
    end

    add_index :customer_import_rows, [ :customer_import_id, :row_number ], unique: true
    add_index :customer_import_rows, [ :customer_import_id, :location_status ]
    add_check_constraint :customer_import_rows,
      "location_status IN ('confirmed', 'needs_review', 'unlocated')",
      name: "customer_import_rows_valid_location_status"
    add_check_constraint :customer_import_rows,
      "(latitude IS NULL AND longitude IS NULL) OR (latitude IS NOT NULL AND longitude IS NOT NULL AND latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180)",
      name: "customer_import_rows_valid_coordinates"
  end
end
