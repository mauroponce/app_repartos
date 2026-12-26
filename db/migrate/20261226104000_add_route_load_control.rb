class AddRouteLoadControl < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :load_control_mode, :string, default: "off", null: false
    add_check_constraint :companies, "load_control_mode IN ('off', 'informative', 'strict')", name: "companies_valid_load_control_mode"

    create_table :route_load_movements do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_route, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.references :product, foreign_key: true
      t.references :returnable_container_type, foreign_key: true
      t.references :sync_operation, foreign_key: true
      t.string :kind, null: false
      t.integer :quantity, null: false
      t.string :origin, null: false
      t.text :reason
      t.datetime :occurred_at, null: false
      t.timestamps
    end
    add_check_constraint :route_load_movements, "quantity > 0", name: "route_load_movements_positive_quantity"
    add_check_constraint :route_load_movements,
      "(product_id IS NULL) <> (returnable_container_type_id IS NULL)", name: "route_load_movements_one_item"
    add_check_constraint :route_load_movements,
      "kind IN ('initial', 'replenishment', 'return_to_depot', 'loss', 'breakage', 'container_load', 'container_return')",
      name: "route_load_movements_valid_kind"
    add_index :route_load_movements, [ :sync_operation_id, :kind, :product_id ], unique: true,
      where: "sync_operation_id IS NOT NULL AND product_id IS NOT NULL", name: "index_route_load_product_sync"
    add_index :route_load_movements, [ :sync_operation_id, :kind, :returnable_container_type_id ], unique: true,
      where: "sync_operation_id IS NOT NULL AND returnable_container_type_id IS NOT NULL", name: "index_route_load_container_sync"

    add_column :sync_operations, :load_warnings, :jsonb, default: [], null: false
    remove_check_constraint :sync_operations, name: "sync_operations_valid_action"
    add_check_constraint :sync_operations,
      "action IN ('close_stop', 'start_route', 'finish_route', 'create_order', 'create_sale', 'collect_payment', 'create_customer', 'create_schedule', 'replenish_load')",
      name: "sync_operations_valid_action"
    add_column :route_reconciliations, :load_snapshot, :jsonb, default: {}, null: false
  end
end
