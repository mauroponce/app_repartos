class CreateDailyDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :delivery_imports do |t|
      t.references :company, null: false, foreign_key: true
      t.references :uploaded_by, null: false, foreign_key: { to_table: :users }
      t.string :filename, null: false
      t.string :status, null: false, default: "review"
      t.integer :total_rows, null: false, default: 0
      t.integer :created_count, null: false, default: 0
      t.integer :updated_count, null: false, default: 0
      t.integer :duplicate_count, null: false, default: 0
      t.jsonb :ignored_headers, null: false, default: []
      t.datetime :committed_at
      t.timestamps
    end

    create_table :deliveries do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.references :stop, null: false, foreign_key: true
      t.string :external_code
      t.string :remito_number
      t.date :scheduled_date, null: false
      t.integer :packages_count, null: false, default: 0
      t.decimal :weight_kg, precision: 10, scale: 2
      t.decimal :amount_to_collect, precision: 12, scale: 2
      t.text :notes
      t.string :window_start
      t.string :window_end
      t.timestamps
      t.index [ :company_id, :external_code ], unique: true,
        where: "external_code IS NOT NULL", name: "index_deliveries_on_company_and_external_code"
      t.index [ :company_id, :customer_id, :scheduled_date, :remito_number ], unique: true,
        where: "remito_number IS NOT NULL", name: "index_deliveries_on_customer_date_remito"
      t.index [ :company_id, :scheduled_date ]
      t.check_constraint "external_code IS NOT NULL OR remito_number IS NOT NULL", name: "deliveries_require_identity"
      t.check_constraint "packages_count >= 0", name: "deliveries_nonnegative_packages"
    end

    create_table :delivery_import_rows do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_import, null: false, foreign_key: true
      t.references :customer, foreign_key: true
      t.references :delivery, foreign_key: true
      t.integer :row_number, null: false
      t.jsonb :data, null: false, default: {}
      t.string :status, null: false, default: "review"
      t.text :message
      t.boolean :excluded, null: false, default: false
      t.boolean :update_existing, null: false, default: false
      t.timestamps
      t.index [ :delivery_import_id, :row_number ], unique: true
      t.index [ :company_id, :status ]
    end
  end
end
