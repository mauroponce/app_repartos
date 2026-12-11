class AddQuickStopsAndScheduleExceptions < ActiveRecord::Migration[8.1]
  def change
    add_column :delivery_orders, :operation_kind, :string, null: false, default: "delivery"
    add_check_constraint :delivery_orders, "operation_kind IN ('delivery', 'visit')", name: "orders_operation_kind"
    add_column :delivery_schedules, :group_key, :uuid
    add_index :delivery_schedules, [ :company_id, :group_key ], name: "schedules_group_key", where: "group_key IS NOT NULL"

    create_table :delivery_schedule_exceptions do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_schedule, null: false, foreign_key: true
      t.date :scheduled_date, null: false
      t.string :reason, null: false, default: "omitted"
      t.timestamps
    end
    add_index :delivery_schedule_exceptions, [ :company_id, :delivery_schedule_id, :scheduled_date ], unique: true, name: "schedule_exceptions_unique_date"
    add_check_constraint :delivery_schedule_exceptions, "reason = 'omitted'", name: "schedule_exceptions_reason"
    add_foreign_key :delivery_schedule_exceptions, :delivery_schedules, column: [ :company_id, :delivery_schedule_id ], primary_key: [ :company_id, :id ], name: "schedule_exceptions_tenant_schedule"
  end
end
