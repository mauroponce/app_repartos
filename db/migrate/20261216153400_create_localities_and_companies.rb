class CreateLocalitiesAndCompanies < ActiveRecord::Migration[8.1]
  def change
    create_table :localities do |t|
      t.string :province_code, null: false
      t.string :province_name, null: false
      t.string :name, null: false
      t.string :normalized_name, null: false
      t.decimal :latitude, precision: 10, scale: 7
      t.decimal :longitude, precision: 10, scale: 7

      t.timestamps
    end

    add_index :localities, [ :province_name, :normalized_name ], unique: true
    add_index :localities, :province_code
    add_index :localities, :province_name

    create_table :companies do |t|
      t.string :name, null: false
      t.string :province_name, null: false, default: "Buenos Aires"
      t.string :time_zone, null: false, default: "America/Argentina/Buenos_Aires"

      t.string :depot_street
      t.string :depot_street_number
      t.references :depot_locality, foreign_key: { to_table: :localities }
      t.decimal :depot_latitude, precision: 10, scale: 7
      t.decimal :depot_longitude, precision: 10, scale: 7
      t.boolean :depot_location_confirmed, null: false, default: false

      t.string :default_departure_time, null: false, default: "08:00"
      t.integer :default_service_minutes, null: false, default: 10
      t.boolean :return_to_depot, null: false, default: true
      t.boolean :use_vehicles, null: false, default: true
      t.boolean :enforce_capacity, null: false, default: false
      t.boolean :active, null: false, default: true

      t.timestamps
    end

    add_check_constraint :companies,
      "(depot_latitude IS NULL AND depot_longitude IS NULL) OR (depot_latitude IS NOT NULL AND depot_longitude IS NOT NULL AND depot_latitude BETWEEN -90 AND 90 AND depot_longitude BETWEEN -180 AND 180)",
      name: "companies_valid_depot_coordinates"
    add_check_constraint :companies,
      "default_departure_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' AND default_service_minutes BETWEEN 0 AND 240",
      name: "companies_valid_routing_defaults"
  end
end
