class AddDriverCustomerCreation < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :driver_customer_creation_enabled, :boolean, default: false, null: false
    add_column :companies, :driver_customer_recurrence_enabled, :boolean, default: false, null: false
    add_reference :customers, :created_by, foreign_key: { to_table: :users }
    add_reference :sync_operations, :customer, foreign_key: true
    remove_check_constraint :sync_operations, name: "sync_operations_valid_action"
    add_check_constraint :sync_operations,
      "action IN ('close_stop', 'start_route', 'finish_route', 'create_order', 'create_sale', 'collect_payment', 'create_customer', 'create_schedule')",
      name: "sync_operations_valid_action"
  end
end
