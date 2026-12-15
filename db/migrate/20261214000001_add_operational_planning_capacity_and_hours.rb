class AddOperationalPlanningCapacityAndHours < ActiveRecord::Migration[8.1]
  def change
    add_column :delivery_orders, :package_count, :integer
    add_column :delivery_schedules, :package_count, :integer
    add_column :vehicles, :package_capacity, :integer
    add_column :users, :display_color, :string, limit: 7
    add_check_constraint :delivery_orders, "package_count IS NULL OR package_count >= 0", name: "orders_package_count_nonnegative"
    add_check_constraint :delivery_schedules, "package_count IS NULL OR package_count >= 0", name: "schedules_package_count_nonnegative"
    add_check_constraint :vehicles, "package_capacity IS NULL OR package_capacity > 0", name: "vehicles_package_capacity_positive"

    create_table :driver_work_periods do |t|
      t.references :company, null: false, foreign_key: true
      t.references :driver, null: false
      t.integer :weekday, null: false
      t.integer :starts_at_minute, null: false
      t.integer :ends_at_minute, null: false
      t.timestamps
    end
    add_index :driver_work_periods, [ :company_id, :driver_id, :weekday ], unique: true, name: "driver_work_period_company_driver_day"
    add_check_constraint :driver_work_periods, "weekday >= 1 AND weekday <= 7 AND starts_at_minute >= 0 AND ends_at_minute <= 1440 AND ends_at_minute > starts_at_minute", name: "driver_work_period_valid"
    add_foreign_key :driver_work_periods, :users, column: [ :company_id, :driver_id ], primary_key: [ :company_id, :id ], name: "driver_work_period_tenant_driver"

    create_table :vehicle_unavailabilities do |t|
      t.references :company, null: false, foreign_key: true
      t.references :vehicle, null: false
      t.date :on_date, null: false
      t.string :reason
      t.timestamps
    end
    add_index :vehicle_unavailabilities, [ :company_id, :vehicle_id, :on_date ], unique: true, name: "vehicle_unavailability_unique"
    add_foreign_key :vehicle_unavailabilities, :vehicles, column: [ :company_id, :vehicle_id ], primary_key: [ :company_id, :id ], name: "vehicle_unavailability_tenant_vehicle"
  end
end
