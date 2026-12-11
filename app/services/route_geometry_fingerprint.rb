class RouteGeometryFingerprint
  def self.for(run)
    company = run.company
    visits = run.visits.loaded? ? run.visits.to_a : run.visits.includes(:customer, :delivery_schedule, :delivery_orders).to_a
    input = [ run.id, run.driver_id, run.scheduled_date, run.routing_origin, run.routing_return_to_depot, run.planning_departure,
      company.attributes.slice("province", "time_zone", "depot_latitude", "depot_longitude", "routing_departure", "routing_service_minutes"),
      visits.map { |visit| [ visit.id, visit.position, visit.customer_id, visit.customer_address, visit.delivery_schedule&.attributes&.slice("preferred_time", "window_start", "window_end"),
        visit.customer.attributes.slice("latitude", "longitude", "address", "city", "location_verification"),
        visit.delivery_orders.sort_by(&:id).map { |order| order.attributes.slice("id", "preferred_time", "window_start", "window_end", "service_minutes") } ] } ]
    Digest::SHA256.hexdigest(JSON.generate(input))
  end
end
