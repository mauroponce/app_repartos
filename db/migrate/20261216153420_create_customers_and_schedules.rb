class CreateCustomersAndSchedules < ActiveRecord::Migration[8.1]
  def change
    create_table :customers do |t|
      t.references :company, null: false, foreign_key: true
      t.string :name, limit: 120, null: false
      t.string :code, limit: 60
      t.string :phone
      t.string :street, null: false
      t.string :street_number
      t.string :address_details
      t.references :locality, null: false, foreign_key: true

      t.decimal :latitude, precision: 10, scale: 7
      t.decimal :longitude, precision: 10, scale: 7
      t.string :location_status, null: false, default: "unlocated"
      t.boolean :location_manually_confirmed, null: false, default: false
      t.datetime :location_confirmed_at

      t.references :usual_driver, foreign_key: { to_table: :users }
      t.string :zone_label

      t.string :time_window_mode, null: false, default: "any"
      t.time :preferred_time
      t.time :window_start
      t.time :window_end

      t.integer :default_packages_count
      t.decimal :default_weight_kg, precision: 10, scale: 2
      t.text :notes
      t.boolean :active, null: false, default: true

      t.timestamps
    end

    add_index :customers, [ :company_id, :code ], unique: true, where: "code IS NOT NULL"
    add_index :customers, [ :company_id, :active, :name ]
    add_index :customers, [ :company_id, :location_status ]
    add_index :customers, [ :company_id, :usual_driver_id ]
    add_check_constraint :customers,
      "location_status IN ('confirmed', 'needs_review', 'unlocated')",
      name: "customers_valid_location_status"
    add_check_constraint :customers,
      "(latitude IS NULL AND longitude IS NULL) OR (latitude IS NOT NULL AND longitude IS NOT NULL AND latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180)",
      name: "customers_valid_coordinates"
    add_check_constraint :customers,
      "NOT location_manually_confirmed OR (location_status = 'confirmed' AND latitude IS NOT NULL AND longitude IS NOT NULL)",
      name: "customers_manual_confirmation_integrity"
    add_check_constraint :customers,
      "time_window_mode IN ('any', 'morning', 'afternoon', 'preferred', 'window')",
      name: "customers_valid_time_window_mode"
    add_check_constraint :customers,
      "(window_start IS NULL AND window_end IS NULL) OR (window_start IS NOT NULL AND window_end IS NOT NULL AND window_end > window_start)",
      name: "customers_valid_time_window_range"

    create_table :customer_schedules do |t|
      t.references :company, null: false, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.integer :weekday, null: false
      t.integer :interval_weeks, null: false, default: 1
      t.date :starts_on, null: false
      t.date :ends_on

      t.string :time_window_mode
      t.time :preferred_time
      t.time :window_start
      t.time :window_end
      t.boolean :active, null: false, default: true

      t.timestamps
    end

    add_index :customer_schedules, [ :company_id, :active, :weekday ]
    add_index :customer_schedules, [ :customer_id, :weekday ]
    add_check_constraint :customer_schedules,
      "weekday BETWEEN 1 AND 7 AND interval_weeks IN (1, 2) AND (ends_on IS NULL OR ends_on >= starts_on)",
      name: "customer_schedules_valid_recurrence"
    add_check_constraint :customer_schedules,
      "time_window_mode IS NULL OR time_window_mode IN ('any', 'morning', 'afternoon', 'preferred', 'window')",
      name: "customer_schedules_valid_time_mode"
    add_check_constraint :customer_schedules,
      "(window_start IS NULL AND window_end IS NULL) OR (window_start IS NOT NULL AND window_end IS NOT NULL AND window_end > window_start)",
      name: "customer_schedules_valid_time_range"
  end
end
