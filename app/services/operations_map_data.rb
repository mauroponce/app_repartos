class OperationsMapData
  # Distinct cobalto line shades; position labels and selected line width carry meaning too.
  COLORS = %w[#2563D9 #1D4FB5 #3B82F6 #0F4CA9 #2F71DA #17418C].freeze

  def initialize(snapshot:, screen: :follow_up)
    @snapshot = snapshot
    @screen = screen
    @coverage = RouteOptimization::Dataset.coverage
    @dataset_identity = RouteOptimization::Dataset.identity
  rescue Osrm::Client::Unavailable
    @coverage = nil
  end

  def as_json(*)
    company = @snapshot.company
    {
      date: @snapshot.date.iso8601,
      current_date: company.local_date.iso8601,
      time_zone: company.time_zone,
      generated_at: @snapshot.now.iso8601,
      depot: company.depot_latitude && company.depot_longitude ? { latitude: company.depot_latitude.to_f, longitude: company.depot_longitude.to_f } : nil,
      vehicles: company.vehicles.active.order(:name).map { |vehicle| { id: vehicle.id, label: vehicle.label } },
      drivers: company.users.active.driver.order(:name).map { |driver| { id: driver.id, name: driver.name } },
      destinations: @snapshot.destination_runs.map { |run| { id: run.id, date: run.scheduled_date.iso8601, name: run.name,
        status: run.status, published: run.published_for_follow_up?, driver: run.driver&.name, vehicle: run.vehicle&.label } },
      runs: visible_runs.each_with_index.map { |run, index| run_data(run, run.driver&.display_color.presence || COLORS[index % COLORS.size], @snapshot.applied_proposal(run)) },
      unassigned: @screen == :planning ? @snapshot.orders.filter_map { |order| unassigned_data(order) if order.pending? && order.visit_id.nil? } : [],
      locations: @screen == :planning ? [] : @snapshot.markers.map { |point| point.slice(:id, :name, :latitude, :longitude, :fresh, :captured_at, :captured_at_iso, :accuracy, :fresh_for_ms) }
    }
  end

  def self.order_detail(order)
    { id: order.id, status: order.status, fulfillment: order.fulfillment_result, kind: order.operation_kind, date: order.scheduled_date.iso8601,
      preferred_time: order.preferred_time&.strftime("%H:%M"),
      window_start: order.window_start&.strftime("%H:%M"), window_end: order.window_end&.strftime("%H:%M") }.merge(
      revision: order.pending? ? OperationsDispatch.revision(order) : nil,
      reschedule_revision: OperationsClosureRescheduler.eligible?(order) ? OperationsDispatch.revision(order) : nil,
      notes: order.notes,
      items: order.delivery_order_items.map { |item| { description: item.description, unit: item.unit,
        requested: item.quantity.to_s("F"), delivered: item.delivery_item&.delivered_quantity&.to_s("F") } }
    )
  end

  private

  def visible_runs
    @screen == :planning ? @snapshot.planning_runs : @snapshot.published_runs
  end

  def run_data(run, color, proposal)
    visits = run.visits.to_a
    counts = @snapshot.visit_counts(run)
    evaluation = @snapshot.evaluation(run)
    estimates = @snapshot.estimates(run).index_by { |row| row["visit_id"] }
    result = proposal.result if proposal && proposal.result["dataset_identity"] == @dataset_identity &&
      RouteGeometryFingerprint.matches?(run, proposal.result["map_fingerprint"])
    planned = result&.dig("proposed")
    manual = run.manual_route_calculation
    planned ||= manual.result if manual&.current_for?(run)
    geometry = valid_geometry(planned&.dig("geometry"))
    planned_stops = geometry && planned["stops"].is_a?(Array) ? planned["stops"].index_by { |stop| stop["id"] } : {}
    {
      id: run.id, name: run.name, driver: run.driver&.name, driver_id: run.driver_id,
      vehicle: run.vehicle&.label, vehicle_id: run.vehicle_id, vehicle_version: run.vehicle_version,
      departure: run.planning_departure || run.company.routing_departure,
      package_count: visits.flat_map(&:delivery_orders).sum { |order| order.package_count.to_i },
      package_capacity: run.vehicle&.package_capacity,
      status: run.status, assignment_version: run.assignment_version,
      declared_started_at: run.declared_started_at&.iso8601, start_received_at: run.start_received_at&.iso8601,
      declared_finished_at: run.declared_finished_at&.iso8601, finish_received_at: run.finish_received_at&.iso8601,
      color: color, geometry: geometry, geometry_state: geometry ? (run.draft? || run.route_publication&.blocked? ? "provisional" : "publicada") : "no_calculada",
      total_stops: counts[:total], confirmed_stops: counts[:confirmed], pending_stops: counts[:pending], completed_stops: counts[:completed], failed_stops: counts[:failed],
      no_merchandise_stops: counts[:no_merchandise], remaining_seconds: evaluation.remaining_seconds,
      driving_seconds: evaluation.driving_seconds, service_seconds: evaluation.service_seconds,
      waiting_seconds: evaluation.waiting_seconds, available_seconds: evaluation.available_seconds,
      scenario_finish_at: evaluation.scenario_finish_at&.iso8601,
      first_stop: visits.first&.customer_name, last_stop: visits.last&.customer_name,
      zones: visits.filter_map { |visit| visit.customer&.city.presence }.uniq.sort,
      risk: evaluation.state,
      risk_detail: evaluation.detail,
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
    deadline = @snapshot.visit_deadline(visit)
    preference = orders.filter_map { |order| @snapshot.preferred_limit(order) }.min
    scenario_arrival = @snapshot.evaluation(run).scenario_arrival_at(visit.id)
    today = @snapshot.date == @snapshot.company.local_date
    risk = if visit.pending? && today && deadline && deadline < @snapshot.now
      "Fuera de horario"
    elsif visit.pending? && deadline && [ arrival, scenario_arrival ].compact.any? { |time| time > deadline }
      "En riesgo"
    elsif visit.pending? && preference && [ arrival, scenario_arrival, (today ? @snapshot.now : nil) ].compact.any? { |time| time > preference }
      "Preferencia posiblemente excedida"
    end
    {
      id: visit.id, customer_id: visit.customer_id, position: visit.position, name: visit.customer_name, address: visit.customer_address,
      status: visit.status, outcome: VisitOutcome.call(visit, orders: orders),
      order_count: orders.size, order_ids: orders.map(&:id),
      package_count: orders.sum { |order| order.package_count.to_i },
      orders: orders.map { |order| order_data(order) },
      phone: visit.customer&.phone, notes: visit.notes,
      latitude: point&.latitude&.to_f, longitude: point&.longitude&.to_f,
      routing_coverage: coverage(point),
      arrival_at: arrival&.iso8601, deadline_at: deadline&.iso8601, preference_limit_at: preference&.iso8601,
      planned_arrival_at: planned_time(run, planned_stop&.dig("arrival")),
      confirmed_at: visit.confirmed_at&.iso8601, recorded_at: visit.recorded_at&.iso8601,
      risk: risk
    }
  rescue ArgumentError, KeyError
    { id: visit.id, customer_id: visit.customer_id, position: visit.position, name: visit.customer_name, address: visit.customer_address,
      status: visit.status, order_count: orders.size, order_ids: orders.map(&:id),
      latitude: point&.latitude&.to_f, longitude: point&.longitude&.to_f, routing_coverage: coverage(point) }
  end

  def unassigned_data(order)
    customer = order.customer
    located = customer.routing_location? && order.customer_address == [ customer.address, customer.city ].compact.join(", ")
    order_data(order).merge(name: order.customer_name, address: order.customer_address, city: customer.city,
      latitude: located ? customer.latitude.to_f : nil, longitude: located ? customer.longitude.to_f : nil,
      location_status: located ? coverage(customer) : "ubicacion_pendiente")
  end

  def order_data(order)
    { id: order.id, status: order.status, fulfillment: order.fulfillment_result, kind: order.operation_kind, date: order.scheduled_date.iso8601,
      package_count: order.package_count,
      preferred_time: order.preferred_time&.strftime("%H:%M"),
      window_start: order.window_start&.strftime("%H:%M"), window_end: order.window_end&.strftime("%H:%M") }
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
