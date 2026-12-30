class AllowVisitedStops < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :stops, name: "stops_valid_status"
    add_check_constraint :stops,
      "status IN ('pending', 'visited', 'delivered', 'no_purchase', 'partially_delivered', 'not_delivered', 'rescheduled', 'skipped')",
      name: "stops_valid_status"
  end
end
