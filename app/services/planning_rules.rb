# Shared operational checks for route preparation and read-only projections.
# Physical packages are explicit; legacy load_units, weights and item counts
# cannot be converted into packages.
class PlanningRules
  Result = Data.define(:package_count, :capacity, :available_packages, :conflicts)

  def self.evaluate(package_counts:, capacity:, vehicle_unavailable:, departure:, work_period:, driver_inactive: false,
    driver_departure_overlap: false, vehicle_departure_overlap: false,
    finish_seconds: nil, capacity_control: true, work_schedule_control: true, work_schedule_configured: false,
    vehicle_present: false, vehicle_required: false)
    counts = Array(package_counts)
    packages = counts.all? { |count| !count.nil? } ? counts.sum : nil
    conflicts = []
    conflicts << :missing_vehicle if vehicle_required && !vehicle_present
    conflicts << :missing_capacity if capacity_control && vehicle_present && capacity.nil?
    conflicts << :unknown_packages if capacity_control && capacity && packages.nil? && counts.any?
    conflicts << :capacity_exceeded if capacity_control && capacity && packages && packages > capacity
    conflicts << :vehicle_unavailable if vehicle_unavailable
    conflicts << :driver_inactive if driver_inactive
    conflicts << :driver_off_shift if work_schedule_control && work_schedule_configured && work_period.nil?
    if work_schedule_control && work_period && departure.present?
      minute = departure[0, 2].to_i * 60 + departure[3, 2].to_i
      conflicts << :outside_work_hours unless minute.between?(work_period.starts_at_minute, work_period.ends_at_minute - 1)
      conflicts << :outside_work_hours if finish_seconds && finish_seconds > work_period.ends_at_minute * 60
    end
    conflicts << :driver_departure_overlap if driver_departure_overlap
    conflicts << :vehicle_departure_overlap if vehicle_departure_overlap
    Result.new(package_count: packages, capacity: capacity,
      available_packages: capacity && packages && capacity - packages, conflicts: conflicts)
  end

  def self.departure_seconds(value)
    return nil unless value.to_s.match?(/\A(?:[01]\d|2[0-3]):[0-5]\d\z/)
    value[0, 2].to_i * 3600 + value[3, 2].to_i * 60
  end

  # An open-ended route only proves a conflict at its departure. A current
  # OSRM calculation can prove an overlap with a later departure as well.
  def self.overlap?(first_departure:, first_finish:, second_departure:, second_finish:, reload_seconds: 0)
    first = departure_seconds(first_departure)
    second = departure_seconds(second_departure)
    return false unless first && second
    return true if first == second
    return first_finish && second < first_finish + reload_seconds if first < second
    second_finish && first < second_finish + reload_seconds
  end

  # The service time is a lower bound. It can prove a conflict, but it must
  # never be presented as a predicted arrival or road duration.
  def self.minimum_finish_seconds(departure:, service_minutes:)
    start = departure_seconds(departure)
    start && start + service_minutes.to_i * 60
  end

  def self.known_finish_seconds(run)
    manual = run.manual_route_calculation
    if manual&.current_for?(run)
      finish = manual.result["finish"]
      return finish if finish.is_a?(Numeric) && finish.finite? && finish >= departure_seconds(run.planning_departure || run.company.routing_departure).to_i
    end
    applied = run.route_optimization_proposals.to_a.reverse.find { |proposal| proposal.status == "applied" }
    return unless applied && applied.result["dataset_identity"] == RouteOptimization::Dataset.identity
    return unless RouteGeometryFingerprint.matches?(run, applied.result["map_fingerprint"])
    finish = applied.result.dig("proposed", "finish")
    finish if finish.is_a?(Numeric) && finish.finite? && finish >= departure_seconds(run.planning_departure || run.company.routing_departure).to_i
  end

  def self.assert_route!(company:, date:, driver:, vehicle:, departure:, orders:, excluding_run: nil, finish_seconds: nil)
    return unless driver || vehicle || company.vehicles_enabled?

    period = company.driver_work_periods.find_by(driver: driver, weekday: date.cwday) if driver
    unavailable = !vehicle.active? || company.vehicle_unavailabilities.exists?(vehicle: vehicle, on_date: date) ||
      company.incidents.unresolved.where(vehicle_blocked: true, delivery_run_id: company.delivery_runs.where(vehicle_id: vehicle.id).select(:id)).exists? if vehicle
    peers = company.delivery_runs.where(scheduled_date: date).where.not(status: "cancelled")
    peers = peers.where.not(id: excluding_run.id) if excluding_run&.persisted?
    peers = peers.where("driver_id = :driver OR vehicle_id = :vehicle", driver: driver&.id || -1, vehicle: vehicle&.id || -1)
      .includes(:company, :manual_route_calculation, :route_optimization_proposals, :delivery_run_driver_changes,
        visits: [ :customer, :delivery_schedule, :delivery_orders ]).to_a
    candidate_finish = finish_seconds || minimum_finish_seconds(departure: departure, service_minutes: orders.sum(&:service_minutes))
    overlaps = peers.filter_map do |peer|
      next if peer.visits.empty?
      peer_departure = peer.planning_departure || company.routing_departure
      peer_finish = known_finish_seconds(peer) || minimum_finish_seconds(departure: peer_departure,
        service_minutes: peer.visits.sum { |visit| visit.delivery_orders.sum(&:service_minutes) })
      next unless overlap?(first_departure: departure, first_finish: candidate_finish,
        second_departure: peer_departure, second_finish: peer_finish,
        reload_seconds: company.reload_minutes * 60)
      peer
    end
    result = evaluate(package_counts: orders.map { |order| order.visit_kind? ? 0 : order.package_count },
      capacity: vehicle&.package_capacity, vehicle_unavailable: unavailable, departure: departure,
      work_period: period, finish_seconds: candidate_finish, driver_inactive: driver && !driver.active?,
      capacity_control: company.vehicles_enabled? && company.capacity_control_enabled?, work_schedule_control: company.work_schedule_enabled?,
      work_schedule_configured: driver && (driver.work_schedule_configured? || driver.driver_work_periods.exists?),
      vehicle_present: vehicle.present?, vehicle_required: company.vehicles_enabled?,
      driver_departure_overlap: driver && overlaps.any? { |peer| peer.driver_id == driver.id },
      vehicle_departure_overlap: vehicle && overlaps.any? { |peer| peer.vehicle_id == vehicle.id })
    raise ArgumentError, "La vuelta tiene conflictos: #{result.conflicts.join(', ')}" if result.conflicts.any?
    result
  end

  def self.assert_existing_run!(run:, orders:, departure: nil)
    actual_departure = run.planning_departure || run.company.routing_departure
    checked_departure = departure || actual_departure
    finish = known_finish_seconds(run) if checked_departure == actual_departure
    assert_route!(company: run.company, date: run.scheduled_date, driver: run.driver,
      vehicle: run.vehicle, departure: checked_departure, finish_seconds: finish,
      orders: orders, excluding_run: run)
  end
end
