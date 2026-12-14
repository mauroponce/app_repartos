class AddTimePreferencesToWeeklyWork < ActiveRecord::Migration[8.1]
  def change
    add_column :delivery_schedules, :time_preference, :string, default: "none", null: false
    add_column :delivery_orders, :time_preference, :string, default: "none", null: false
    execute "UPDATE delivery_schedules SET time_preference = CASE WHEN window_start IS NOT NULL THEN 'window' WHEN preferred_time IS NOT NULL THEN 'preferred' ELSE 'none' END"
    execute "UPDATE delivery_orders SET time_preference = CASE WHEN window_start IS NOT NULL THEN 'window' WHEN preferred_time IS NOT NULL THEN 'preferred' ELSE 'none' END"
    add_check_constraint :delivery_schedules, "time_preference IN ('none', 'morning', 'afternoon', 'preferred', 'window')", name: "delivery_schedules_time_preference"
    add_check_constraint :delivery_orders, "time_preference IN ('none', 'morning', 'afternoon', 'preferred', 'window')", name: "delivery_orders_time_preference"
  end
end
