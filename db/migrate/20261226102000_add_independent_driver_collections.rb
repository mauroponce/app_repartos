class AddIndependentDriverCollections < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :driver_independent_collections_enabled, :boolean, default: false, null: false
    add_reference :water_payments, :delivery_route, foreign_key: true
    execute <<~SQL
      UPDATE water_payments SET delivery_route_id = stops.delivery_route_id
      FROM stops WHERE water_payments.stop_id = stops.id
    SQL
    remove_check_constraint :sync_operations, name: "sync_operations_valid_action"
    add_check_constraint :sync_operations,
      "action IN ('close_stop', 'start_route', 'finish_route', 'create_order', 'create_sale', 'collect_payment')",
      name: "sync_operations_valid_action"
  end
end
