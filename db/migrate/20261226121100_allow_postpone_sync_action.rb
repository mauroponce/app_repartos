class AllowPostponeSyncAction < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :sync_operations, name: "sync_operations_valid_action"
    add_check_constraint :sync_operations,
      "action IN ('close_stop', 'postpone_stop', 'start_route', 'finish_route', 'create_order', 'create_sale', 'collect_payment', 'create_customer', 'create_schedule', 'replenish_load', 'mark_commercial_opportunity')",
      name: "sync_operations_valid_action"
  end
end
