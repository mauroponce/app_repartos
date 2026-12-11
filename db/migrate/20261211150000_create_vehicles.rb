class CreateVehicles < ActiveRecord::Migration[8.1]
  def change
    create_table :vehicles do |t|
      t.references :company, null: false, foreign_key: true
      t.string :name, null: false
      t.string :license_plate
      t.string :kind, null: false, default: "van"
      t.string :status, null: false, default: "active"
      t.decimal :capacity_quantity, precision: 12, scale: 3
      t.string :capacity_unit
      t.bigint :usual_driver_id
      t.timestamps
    end
    add_index :vehicles, [ :company_id, :id ], unique: true
    add_index :vehicles, [ :company_id, :license_plate ], unique: true, where: "license_plate IS NOT NULL"
    add_foreign_key :vehicles, :users, column: [ :company_id, :usual_driver_id ], primary_key: [ :company_id, :id ]
    add_check_constraint :vehicles, "kind IN ('car', 'van', 'truck', 'other')", name: "vehicles_valid_kind"
    add_check_constraint :vehicles, "status IN ('active', 'inactive')", name: "vehicles_valid_status"
    add_check_constraint :vehicles, "(capacity_quantity IS NULL AND capacity_unit IS NULL) OR (capacity_quantity > 0 AND capacity_unit IS NOT NULL AND btrim(capacity_unit) <> '')", name: "vehicles_capacity_with_unit"

    add_reference :delivery_runs, :vehicle, foreign_key: true
    add_column :delivery_runs, :vehicle_version, :integer, null: false, default: 0
    add_check_constraint :delivery_runs, "vehicle_version >= 0", name: "runs_vehicle_version"
    add_foreign_key :delivery_runs, :vehicles, column: [ :company_id, :vehicle_id ], primary_key: [ :company_id, :id ], name: "runs_vehicle_tenant"

    create_table :delivery_run_vehicle_changes do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_run, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.bigint :from_vehicle_id
      t.bigint :to_vehicle_id
      t.integer :vehicle_version, null: false
      t.string :reason, null: false
      t.timestamps
    end
    add_index :delivery_run_vehicle_changes, [ :delivery_run_id, :vehicle_version ], unique: true, name: "vehicle_changes_run_version"
    add_foreign_key :delivery_run_vehicle_changes, :delivery_runs, column: [ :company_id, :delivery_run_id ], primary_key: [ :company_id, :id ], name: "vehicle_changes_run_tenant"
    add_foreign_key :delivery_run_vehicle_changes, :users, column: [ :company_id, :user_id ], primary_key: [ :company_id, :id ], name: "vehicle_changes_user_tenant"
    add_foreign_key :delivery_run_vehicle_changes, :vehicles, column: [ :company_id, :from_vehicle_id ], primary_key: [ :company_id, :id ], name: "vehicle_changes_from_tenant"
    add_foreign_key :delivery_run_vehicle_changes, :vehicles, column: [ :company_id, :to_vehicle_id ], primary_key: [ :company_id, :id ], name: "vehicle_changes_to_tenant"
  end
end
