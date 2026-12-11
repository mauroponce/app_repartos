class AddDriverRunEvents < ActiveRecord::Migration[8.1]
  def change
    change_column_null :driver_sync_operations, :visit_id, true
    add_reference :driver_sync_operations, :delivery_run, foreign_key: true
    add_check_constraint :driver_sync_operations, "(visit_id IS NOT NULL) <> (delivery_run_id IS NOT NULL)", name: "driver_operation_visit_or_run"
    add_column :delivery_runs, :declared_started_at, :datetime
    add_column :delivery_runs, :start_received_at, :datetime
    add_column :delivery_runs, :declared_finished_at, :datetime
    add_column :delivery_runs, :finish_received_at, :datetime
  end
end
