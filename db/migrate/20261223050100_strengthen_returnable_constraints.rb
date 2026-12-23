class StrengthenReturnableConstraints < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :stop_product_lines, name: "stop_lines_valid_container_snapshot"
    add_check_constraint :stop_product_lines, "(NOT container_snapshot_known) OR (returnable_container_type_id IS NULL AND containers_per_unit IS NULL) OR (returnable_container_type_id IS NOT NULL AND containers_per_unit IS NOT NULL AND containers_per_unit > 0)", name: "stop_lines_valid_container_snapshot"
    remove_check_constraint :water_container_movements, name: "water_movements_valid_balance"
    add_check_constraint :water_container_movements, "((size_liters IS NOT NULL AND size_liters IN (12, 20)) OR (size_liters IS NULL AND returnable_container_type_id IS NOT NULL)) AND balance_before >= 0 AND balance_after >= 0 AND balance_after = balance_before + delta", name: "water_movements_valid_balance"
  end

  def down
    remove_check_constraint :stop_product_lines, name: "stop_lines_valid_container_snapshot"
    add_check_constraint :stop_product_lines, "(NOT container_snapshot_known) OR (returnable_container_type_id IS NULL AND containers_per_unit IS NULL) OR (returnable_container_type_id IS NOT NULL AND containers_per_unit > 0)", name: "stop_lines_valid_container_snapshot"
    remove_check_constraint :water_container_movements, name: "water_movements_valid_balance"
    add_check_constraint :water_container_movements, "(size_liters IN (12, 20) OR (size_liters IS NULL AND returnable_container_type_id IS NOT NULL)) AND balance_before >= 0 AND balance_after >= 0 AND balance_after = balance_before + delta", name: "water_movements_valid_balance"
  end
end
