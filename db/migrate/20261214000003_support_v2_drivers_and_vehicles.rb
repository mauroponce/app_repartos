class SupportV2DriversAndVehicles < ActiveRecord::Migration[8.1]
  def change
    change_column_null :users, :email_address, true
    change_column_null :users, :password_digest, true

    add_column :vehicles, :mileage_km, :integer
    add_column :vehicles, :notes, :string, limit: 180
    add_check_constraint :vehicles, "mileage_km IS NULL OR mileage_km >= 0", name: "vehicles_mileage_nonnegative"
    remove_check_constraint :vehicles, name: "vehicles_valid_kind"
    add_check_constraint :vehicles, "kind::text = ANY (ARRAY['utility'::character varying, 'van'::character varying, 'truck'::character varying, 'car'::character varying, 'motorcycle'::character varying]::text[])", name: "vehicles_valid_kind"
    remove_check_constraint :vehicles, name: "vehicles_valid_status"
    add_check_constraint :vehicles, "status::text = ANY (ARRAY['active'::character varying, 'shop'::character varying, 'inactive'::character varying]::text[])", name: "vehicles_valid_status"
    remove_index :vehicles, name: "index_vehicles_on_company_id_and_license_plate"
    add_index :vehicles, "company_id, (regexp_replace(upper(license_plate), '[^A-Z0-9]', '', 'g'))",
      unique: true, where: "license_plate IS NOT NULL", name: "vehicles_normalized_plate_unique"
  end
end
