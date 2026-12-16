class CreateUsersSessionsVehiclesAndAbsences < ActiveRecord::Migration[8.1]
  def change
    create_table :vehicles do |t|
      t.references :company, null: false, foreign_key: true
      t.string :name, null: false
      t.string :license_plate
      t.string :vehicle_type, null: false, default: "van"
      t.integer :capacity_packages
      t.decimal :capacity_weight_kg, precision: 10, scale: 2
      t.string :status, null: false, default: "active"
      t.text :notes

      t.timestamps
    end

    add_index :vehicles, [ :company_id, :license_plate ], unique: true, where: "license_plate IS NOT NULL"
    add_index :vehicles, [ :company_id, :status ]
    add_check_constraint :vehicles,
      "vehicle_type IN ('van', 'truck', 'car', 'motorcycle', 'other')",
      name: "vehicles_valid_type"
    add_check_constraint :vehicles,
      "status IN ('active', 'maintenance', 'inactive')",
      name: "vehicles_valid_status"
    add_check_constraint :vehicles,
      "(capacity_packages IS NULL OR capacity_packages > 0) AND (capacity_weight_kg IS NULL OR capacity_weight_kg > 0)",
      name: "vehicles_positive_capacities"

    create_table :users do |t|
      t.references :company, foreign_key: true
      t.string :name, null: false
      t.string :email_address, null: false
      t.string :password_digest, null: false
      t.string :role, null: false, default: "driver"
      t.string :phone
      t.string :color, null: false, default: "#2362d4"
      t.references :usual_vehicle, foreign_key: { to_table: :vehicles }
      t.jsonb :work_schedule, null: false, default: {}
      t.boolean :active, null: false, default: true

      t.timestamps
    end

    add_index :users, :email_address, unique: true
    add_index :users, [ :company_id, :role, :active ]
    add_check_constraint :users,
      "role IN ('super_admin', 'admin', 'driver')",
      name: "users_valid_role"
    add_check_constraint :users,
      "role = 'super_admin' OR company_id IS NOT NULL",
      name: "users_tenant_required_unless_super_admin"

    create_table :sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.string :ip_address
      t.string :user_agent

      t.timestamps
    end

    create_table :driver_absences do |t|
      t.references :company, null: false, foreign_key: true
      t.references :driver, null: false, foreign_key: { to_table: :users }
      t.references :replacement_driver, foreign_key: { to_table: :users }
      t.date :starts_on, null: false
      t.date :ends_on, null: false
      t.string :reason, null: false, default: "day_off"
      t.text :notes

      t.timestamps
    end

    add_index :driver_absences, [ :company_id, :starts_on, :ends_on ]
    add_index :driver_absences, [ :company_id, :driver_id, :starts_on ]
    add_check_constraint :driver_absences,
      "ends_on >= starts_on AND (replacement_driver_id IS NULL OR replacement_driver_id <> driver_id)",
      name: "driver_absences_valid_range_and_replacement"
    add_check_constraint :driver_absences,
      "reason IN ('sick', 'vacation', 'day_off', 'other')",
      name: "driver_absences_valid_reason"
  end
end
