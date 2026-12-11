class OperationsMapData
  COLORS = %w[#7958b6 #227a53 #b35a20 #286fa6 #a54276 #667a1f].freeze

  def initialize(snapshot:)
    @snapshot = snapshot
    @coverage = RouteOptimization::Dataset.coverage
    @dataset_identity = RouteOptimization::Dataset.identity
  rescue Osrm::Client::Unavailable
    @coverage = nil
  end

  def as_json(*)
    company = @snapshot.company
    proposals = company.route_optimization_proposals.where(delivery_run_id: @snapshot.runs.map(&:id), status: "applied")
      .order(applied_at: :desc, id: :desc).group_by(&:delivery_run_id)
    {
      date: @snapshot.date.iso8601,
      time_zone: company.time_zone,
      generated_at: @snapshot.now.iso8601,
      depot: company.depot_latitude && company.depot_longitude ? { latitude: company.depot_latitude.to_f, longitude: company.depot_longitude.to_f } : nil,
      runs: @snapshot.runs.each_with_index.map { |run, index| run_data(run, COLORS[index % COLORS.size], proposals[run.id]&.first) },
      unassigned: @snapshot.orders.filter_map { |order| unassigned_data(order) if order.pending? && order.visit_id.nil? },
      locations: @snapshot.markers.map { |point| point.slice(:id, :name, :latitude, :longitude, :fresh, :captured_at, :captured_at_iso, :accuracy, :fresh_for_ms) }
    }
  end

  private

  def run_data(run, color, proposal)
    visits = run.visits.to_a
    pending = visits.count(&:pending?)
    failed = visits.count { |visit| !visit.pending? && !visit.completed? }
    estimates = @snapshot.estimates(run).index_by { |row| row["visit_id"] }
    result = proposal.result if proposal && proposal.result["dataset_identity"] == @dataset_identity &&
      proposal.result["map_fingerprint"] == RouteGeometryFingerprint.for(run)
    planned = result&.dig("proposed")
    geometry = valid_geometry(planned&.dig("geometry"))
    planned_stops = geometry && planned["stops"].is_a?(Array) ? planned["stops"].index_by { |stop| stop["id"] } : {}
    {
      id: run.id, name: run.name, driver: run.driver&.name, driver_id: run.driver_id,
      status: run.status, assignment_version: run.assignment_version,
      color: color, geometry: geometry, geometry_state: geometry ? (run.draft? || run.route_publication&.blocked? ? "provisional" : "publicada") : "no_calculada",
      total_stops: visits.size, pending_stops: pending, completed_stops: visits.count(&:completed?), failed_stops: failed,
      first_stop: visits.first&.customer_name, last_stop: visits.last&.customer_name,
      zones: visits.filter_map { |visit| visit.customer&.city.presence }.uniq.sort,
      risk: @snapshot.run_risk(run),
      risk_detail: @snapshot.run_risk_explanation(run),
      finish_at: @snapshot.estimate_data(run)["finish_at"],
      planned_finish_at: geometry ? planned_time(run, planned["finish"]) : nil,
      estimate_complete: @snapshot.estimate_data(run)["complete"] == true,
      stops: visits.map { |visit| stop_data(run, visit, estimates[visit.id], planned_stops[visit.id]) }
    }
  end

  def stop_data(run, visit, estimate, planned_stop)
    orders = visit.delivery_orders.to_a
    point = visit.current_customer_location? ? visit.customer : nil
    arrival = Time.iso8601(estimate.fetch("arrival_at")) if estimate
    deadline = orders.filter_map { |order| @snapshot.deadline(order) }.min
    {
      id: visit.id, position: visit.position, name: visit.customer_name, address: visit.customer_address,
      status: visit.status, outcome: orders.any? { |order| order.fulfillment_result == "partial" } ? "partial" : nil,
      order_count: orders.size, order_ids: orders.map(&:id),
      latitude: point&.latitude&.to_f, longitude: point&.longitude&.to_f,
      routing_coverage: coverage(point),
      arrival_at: arrival&.iso8601, deadline_at: deadline&.iso8601,
      planned_arrival_at: planned_time(run, planned_stop&.dig("arrival")),
      confirmed_at: visit.confirmed_at&.iso8601, recorded_at: visit.recorded_at&.iso8601,
      risk: visit.pending? && deadline && (deadline < @snapshot.now || arrival && arrival > deadline) ? "Fuera de horario" : nil
    }
  rescue ArgumentError, KeyError
    { id: visit.id, position: visit.position, name: visit.customer_name, address: visit.customer_address,
      status: visit.status, order_count: orders.size, order_ids: orders.map(&:id),
      latitude: point&.latitude&.to_f, longitude: point&.longitude&.to_f, routing_coverage: coverage(point) }
  end

  def unassigned_data(order)
    customer = order.customer
    return unless customer.routing_location? && order.customer_address == [ customer.address, customer.city ].compact.join(", ")
    { id: order.id, name: order.customer_name, latitude: customer.latitude.to_f, longitude: customer.longitude.to_f }
  end

  def valid_geometry(geometry)
    return unless geometry.is_a?(Hash) && geometry["type"] == "LineString"
    points = geometry["coordinates"]
    return unless points.is_a?(Array) && points.size.between?(2, 100_000)
    return unless points.all? { |point| point.is_a?(Array) && point.size == 2 && point[0].is_a?(Numeric) && point[1].is_a?(Numeric) && point[0].finite? && point[1].finite? && point[0].between?(-180, 180) && point[1].between?(-90, 90) }
    geometry
  end

  def planned_time(run, seconds)
    return unless seconds.is_a?(Numeric) && seconds.finite? && seconds.between?(0, 604_800)
    day = run.scheduled_date
    ActiveSupport::TimeZone[run.company.time_zone].local(day.year, day.month, day.day).advance(seconds: seconds).iso8601
  end

  def coverage(customer)
    return "ubicacion_pendiente" unless customer
    return "desconocida" unless @coverage
    customer.longitude.to_f.between?(@coverage[0], @coverage[2]) && customer.latitude.to_f.between?(@coverage[1], @coverage[3]) ? "disponible" : "fuera_de_cobertura"
  end
end
