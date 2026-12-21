class AllowStopCorrectionRouteEvents < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :delivery_route_events, name: "delivery_route_events_valid_kind"
    add_check_constraint :delivery_route_events,
      "kind IN ('created', 'published', 'driver_changed', 'vehicle_changed', 'started', 'incident_reported', 'completed', 'stop_corrected')",
      name: "delivery_route_events_valid_kind"
  end
end
