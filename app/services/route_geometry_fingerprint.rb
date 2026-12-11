class RouteGeometryFingerprint
  def self.for(run)
    digest(run, include_driver: false)
  end

  # Existing publications used the responsible driver in the fingerprint.
  # Accept that historical format for the current or an audited former driver.
  def self.matches?(run, stored)
    return false if stored.blank?
    return true if stored == self.for(run)
    previous = if run.delivery_run_driver_changes.loaded?
      run.delivery_run_driver_changes.map(&:from_driver_id)
    else
      run.company.delivery_run_driver_changes.where(delivery_run_id: run.id).distinct.pluck(:from_driver_id)
    end
    ids = [ run.driver_id ] + previous
    ids.compact.uniq.any? { |id| stored == digest(run, include_driver: true, driver_id: id) }
  end

  def self.digest(run, include_driver:, driver_id: nil)
    company = run.company
    visits = run.visits.loaded? ? run.visits.to_a : run.visits.includes(:customer, :delivery_schedule, :delivery_orders).to_a
    input = [ run.id ]
    input << driver_id if include_driver
    input.concat([ run.scheduled_date, run.routing_origin, run.routing_return_to_depot, run.planning_departure,
      company.attributes.slice(*(include_driver ? %w[province time_zone depot_latitude depot_longitude routing_departure routing_service_minutes] : %w[province time_zone depot_latitude depot_longitude routing_departure routing_return_to_depot routing_service_minutes])),
      visits.map { |visit| [ visit.id, visit.position, visit.customer_id, visit.customer_address, visit.delivery_schedule&.attributes&.slice("preferred_time", "window_start", "window_end"),
        visit.customer.attributes.slice("latitude", "longitude", "address", "city", "location_verification"),
        visit.delivery_orders.sort_by(&:id).map { |order| order.attributes.slice("id", "preferred_time", "window_start", "window_end", "service_minutes") } ] } ])
    Digest::SHA256.hexdigest(JSON.generate(input))
  end
end
