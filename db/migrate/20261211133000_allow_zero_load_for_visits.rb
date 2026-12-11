class AllowZeroLoadForVisits < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :delivery_orders, name: "orders_load_units"
    execute "UPDATE delivery_orders SET load_units = 0 WHERE operation_kind = 'visit'"
    add_check_constraint :delivery_orders, "(operation_kind = 'visit' AND load_units = 0) OR (operation_kind = 'delivery' AND load_units BETWEEN 1 AND 1000000)", name: "orders_load_units"
  end

  def down
    remove_check_constraint :delivery_orders, name: "orders_load_units"
    execute "UPDATE delivery_orders SET load_units = 1 WHERE operation_kind = 'visit'"
    add_check_constraint :delivery_orders, "load_units >= 1 AND load_units <= 1000000", name: "orders_load_units"
  end
end
