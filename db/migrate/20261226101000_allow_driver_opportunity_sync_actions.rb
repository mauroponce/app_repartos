class AllowDriverOpportunitySyncActions < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :sync_operations, name: "sync_operations_valid_action"
    add_check_constraint :sync_operations,
      "action IN ('close_stop', 'start_route', 'finish_route', 'create_order', 'create_sale')",
      name: "sync_operations_valid_action"
  end
end
