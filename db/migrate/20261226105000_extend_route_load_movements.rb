class ExtendRouteLoadMovements < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :route_load_movements, name: "route_load_movements_valid_kind"
    add_check_constraint :route_load_movements,
      "kind IN ('initial', 'replenishment', 'customer_return', 'return_to_depot', 'loss', 'breakage', 'container_load', 'container_return', 'adjustment_in', 'adjustment_out')",
      name: "route_load_movements_valid_kind"
  end
end
