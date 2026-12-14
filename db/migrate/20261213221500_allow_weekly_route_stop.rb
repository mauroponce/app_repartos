class AllowWeeklyRouteStop < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :weekly_route_exceptions, name: "weekly_route_exception_kind"
    add_check_constraint :weekly_route_exceptions, "kind IN ('skip', 'stop')", name: "weekly_route_exception_kind"
  end
end
