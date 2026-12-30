class AllowCreateVisitSyncAction < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :sync_operations, name: "sync_operations_valid_action"
    add_check_constraint :sync_operations,
      "action IN ('close_stop', 'confirm_visit', 'reopen_visit', 'postpone_stop', 'cancel_postponement', 'start_route', 'finish_route', 'create_order', 'create_sale', 'collect_payment', 'create_customer', 'create_schedule', 'create_visit', 'replenish_load', 'mark_commercial_opportunity')",
      name: "sync_operations_valid_action"
  end
end
