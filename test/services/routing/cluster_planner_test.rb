require "test_helper"

class Routing::ClusterPlannerTest < ActiveSupport::TestCase
  setup do
    @banfield = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield", latitude: -34.7433, longitude: -58.3958)
    @company = Company.create!(
      name: "Logística AMBA",
      province_name: "Buenos Aires",
      depot_latitude: -34.7583,
      depot_longitude: -58.4148,
      default_departure_time: "08:00",
      default_service_minutes: 10,
      return_to_depot: true,
      use_vehicles: true,
      enforce_capacity: true
    )

    @vehicle = @company.vehicles.create!(name: "Kangoo 1", capacity_packages: 15, status: "active")
    @driver_a = @company.users.create!(name: "Camila", email_address: "camila@test.com", password: "password123", role: "driver", usual_vehicle: @vehicle)
    @driver_b = @company.users.create!(name: "Lucas", email_address: "lucas@test.com", password: "password123", role: "driver")
    @date = Date.new(2026, 12, 16)
  end

  test "clusters by usual driver, respects absence coverage, splits capacity, and runs 2-opt" do
    # Driver A está ausente y lo cubre Driver B
    @company.driver_absences.create!(
      driver: @driver_a,
      replacement_driver: @driver_b,
      starts_on: @date,
      ends_on: @date,
      reason: "sick"
    )

    c1 = @company.customers.create!(name: "Tarde", street: "Calle 1", locality: @banfield, latitude: -34.7400, longitude: -58.3900, location_status: "confirmed", usual_driver: @driver_a)
    c2 = @company.customers.create!(name: "Temprano", street: "Calle 2", locality: @banfield, latitude: -34.7490, longitude: -58.3960, location_status: "confirmed", usual_driver: @driver_a)

    @company.stops.create!(scheduled_date: @date, customer: c1, packages_count: 5, time_window_mode: "window", window_start: "10:00", window_end: "12:00")
    @company.stops.create!(scheduled_date: @date, customer: c2, packages_count: 5, time_window_mode: "window", window_start: "08:00", window_end: "09:00")

    routes = Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call

    assert_equal 1, routes.size
    route = routes.first
    assert_equal @driver_b.id, route.driver_id
    assert_nil route.vehicle_id
    assert_empty route.publication_errors
    assert route.estimated_distance_km.positive?
    assert route.estimated_finish_time.present?

    ordered_names = route.stops.ordered.map { |s| s.customer.name }
    assert_equal [ "Temprano", "Tarde" ], ordered_names
  end

  test "balances floating clusters by vehicle capacity_packages and capacity_weight_kg" do
    vehicle_b = @company.vehicles.create!(name: "Partner 2", capacity_packages: 20, capacity_weight_kg: 200, status: "active")
    @vehicle.update!(capacity_packages: 10, capacity_weight_kg: 100)
    @driver_b.update!(usual_vehicle: vehicle_b)

    lomas = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Lomas", latitude: -34.7600, longitude: -58.4000)

    # Driver A ya tiene una parada habitual que casi llena su capacidad (8/10 bultos, 80/100 kg)
    c_a = @company.customers.create!(name: "Cliente A", street: "Av A 100", locality: @banfield, latitude: -34.7450, longitude: -58.3950, location_status: "confirmed", usual_driver: @driver_a)
    @company.stops.create!(scheduled_date: @date, customer: c_a, packages_count: 8, weight_kg: 80)

    # Parada flotante en otra localidad (5 bultos, 50 kg): excedería Driver A, debe ir a Driver B
    c_float = @company.customers.create!(name: "Cliente Flotante", street: "Av B 200", locality: lomas, latitude: -34.7460, longitude: -58.3960, location_status: "confirmed")
    float_stop = @company.stops.create!(scheduled_date: @date, customer: c_float, packages_count: 5, weight_kg: 50)

    routes = Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call

    assert_equal 2, routes.size
    assert_equal @driver_b.id, float_stop.reload.delivery_route.driver_id
  end

  test "keeps all stops of a usual driver in a single daily route without splitting into multiple routes" do
    @vehicle.update!(capacity_packages: 10, capacity_weight_kg: 100)
    existing_route = @company.delivery_routes.create!(
      scheduled_date: @date,
      driver: @driver_a,
      vehicle: @vehicle,
      status: "draft",
      departure_time: "08:00",
      origin_type: "depot",
      return_to_depot: true
    )

    c_existing = @company.customers.create!(name: "Ya en ruta", street: "Calle 0", locality: @banfield, latitude: -34.7410, longitude: -58.3910, location_status: "confirmed", usual_driver: @driver_a)
    @company.stops.create!(scheduled_date: @date, customer: c_existing, delivery_route: existing_route, position: 1, packages_count: 7, weight_kg: 70)

    c1 = @company.customers.create!(name: "Parada 2", street: "Calle 1", locality: @banfield, latitude: -34.7420, longitude: -58.3920, location_status: "confirmed", usual_driver: @driver_a)
    c2 = @company.customers.create!(name: "Parada 3", street: "Calle 2", locality: @banfield, latitude: -34.7430, longitude: -58.3930, location_status: "confirmed", usual_driver: @driver_a)

    stop_2 = @company.stops.create!(scheduled_date: @date, customer: c1, packages_count: 3, weight_kg: 20)
    stop_3 = @company.stops.create!(scheduled_date: @date, customer: c2, packages_count: 4, weight_kg: 30)

    routes = Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call

    assert_equal 1, routes.size
    assert_equal existing_route.id, stop_2.reload.delivery_route_id
    assert_equal existing_route.id, stop_3.reload.delivery_route_id
    assert_equal @vehicle.id, existing_route.reload.vehicle_id
    assert existing_route.reload.exceeds_capacity?
  end

  test "respeta una desasignación manual salvo distribución explícita" do
    client = @company.customers.create!(name: "Decisión manual", street: "Mitre", locality: @banfield,
      latitude: -34.74, longitude: -58.39, location_status: "confirmed", usual_driver: @driver_a)
    stop = @company.stops.create!(scheduled_date: @date, customer: client, assignment_locked: true)

    assert_empty Routing::ClusterPlanner.new(company: @company, scheduled_date: @date).call
    assert_nil stop.reload.delivery_route_id

    Routing::ClusterPlanner.new(company: @company, scheduled_date: @date, include_manual: true).call
    assert_equal @driver_a.id, stop.reload.delivery_route.driver_id
  end

  test "route estimator excludes skipped stops from distance, duration, and ETA" do
    route = @company.delivery_routes.create!(
      scheduled_date: @date,
      driver: @driver_a,
      vehicle: @vehicle,
      status: "draft",
      departure_time: "08:00",
      origin_type: "depot",
      return_to_depot: true
    )

    c_active = @company.customers.create!(name: "Activa", street: "Calle 1", locality: @banfield, latitude: -34.7433, longitude: -58.3958, location_status: "confirmed")
    c_skipped = @company.customers.create!(name: "Saltada", street: "Lejos 999", locality: @banfield, latitude: -34.6037, longitude: -58.3816, location_status: "confirmed")

    @company.stops.create!(scheduled_date: @date, customer: c_active, delivery_route: route, position: 1, status: "pending")
    Routing::RouteEstimator.new(route).call(optimize: false)
    dist_without_skipped = route.reload.estimated_distance_km
    dur_without_skipped = route.estimated_duration_minutes

    @company.stops.create!(scheduled_date: @date, customer: c_skipped, delivery_route: route, position: 2, status: "skipped")
    Routing::RouteEstimator.new(route).call(optimize: false)

    assert_equal dist_without_skipped, route.reload.estimated_distance_km
    assert_equal dur_without_skipped, route.estimated_duration_minutes
  end

  test "two_opt_optimizer untangles suboptimal order using precomputed matrix and supports custom street_factor" do
    c1 = @company.customers.create!(name: "Cercana", street: "C1", locality: @banfield, latitude: -34.7500, longitude: -58.4100, location_status: "confirmed")
    c2 = @company.customers.create!(name: "Lejana", street: "C2", locality: @banfield, latitude: -34.7100, longitude: -58.3700, location_status: "confirmed")
    c3 = @company.customers.create!(name: "Media", street: "C3", locality: @banfield, latitude: -34.7300, longitude: -58.3900, location_status: "confirmed")

    s_near = @company.stops.create!(scheduled_date: @date, customer: c1)
    s_far = @company.stops.create!(scheduled_date: @date, customer: c2)
    s_mid = @company.stops.create!(scheduled_date: @date, customer: c3)

    evaluator = Routing::TimeWindowEvaluator.new(
      departure_time: "08:00",
      service_minutes: 10,
      depot_coord: @company.depot_coordinates,
      origin_type: "depot",
      return_to_depot: false,
      street_factor: 1.35
    )

    crossed_order = [ s_far, s_near, s_mid ]
    optimized = Routing::TwoOptOptimizer.new(evaluator).optimize(crossed_order)

    assert_operator evaluator.evaluate(optimized).total_cost, :<=, evaluator.evaluate(crossed_order).total_cost
    assert_equal [ s_near, s_mid, s_far ], optimized

    base_km = Routing::DistanceCalculator.street_distance_km(c1.coordinates, c2.coordinates, street_factor: 1.0)
    scaled_km = Routing::DistanceCalculator.street_distance_km(c1.coordinates, c2.coordinates, street_factor: 1.5)
    assert_in_delta base_km * 1.5, scaled_km, 0.001
  end

  test "materialize_day_stops auto-assigns recurring stops with active usual_driver into driver route and leaves others unassigned" do
    monday = Date.new(2026, 12, 21) # cwday 1 (lunes)

    c_tomas_1 = @company.customers.create!(name: "Dia Bynnon", street: "Bynnon 1839", locality: @banfield, latitude: -34.7450, longitude: -58.3950, location_status: "confirmed", usual_driver: @driver_a)
    c_tomas_2 = @company.customers.create!(name: "Hilda Burzaco", street: "Espora 3173", locality: @banfield, latitude: -34.7500, longitude: -58.3900, location_status: "confirmed", usual_driver: @driver_a)
    c_floating = @company.customers.create!(name: "Sin Habitual", street: "Alsina 100", locality: @banfield, latitude: -34.7420, longitude: -58.3980, location_status: "confirmed", usual_driver: nil)

    c_tomas_1.customer_schedules.create!(company: @company, weekday: 1, interval_weeks: 1, starts_on: Date.new(2026, 12, 17), time_window_mode: "window", window_start: "09:00", window_end: "12:00", active: true)
    c_tomas_2.customer_schedules.create!(company: @company, weekday: 1, interval_weeks: 1, starts_on: Date.new(2026, 12, 17), time_window_mode: "afternoon", active: true)
    c_floating.customer_schedules.create!(company: @company, weekday: 1, interval_weeks: 1, starts_on: Date.new(2026, 12, 17), active: true)

    created = Planning::MaterializeDayStops.new(company: @company, scheduled_date: monday).call
    assert_equal 3, created

    routes = @company.delivery_routes.for_date(monday).to_a
    assert_equal 1, routes.size
    assert_equal @driver_a.id, routes.first.driver_id
    assert_equal [ "Dia Bynnon", "Hilda Burzaco" ], routes.first.stops.ordered.map { |s| s.customer.name }

    unassigned = @company.stops.for_date(monday).unassigned
    assert_equal [ c_floating.id ], unassigned.pluck(:customer_id)
  end
end
