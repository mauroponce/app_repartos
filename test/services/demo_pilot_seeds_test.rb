require "test_helper"

class DemoPilotSeedsTest < ActiveSupport::TestCase
  test "isolated pilot scenario has honest map points and preserved delivery history" do
    company = Company.create!(name: "Escenario de prueba", province: "Buenos Aires",
      routing_workday_minutes: 480, depot_latitude: -34.797, depot_longitude: -58.34, routing_return_to_depot: true)
    DemoPilotSeeds.new(company).populate
    DemoPilotSeeds.new(company).ensure_previous
    DemoPilotSeeds.new(company).ensure_recurring
    DemoPilotSeeds.new(company).ensure_recurring
    DemoPilotSeeds.new(company).ensure_scale
    DemoPilotSeeds.new(company).ensure_scale
    DemoPilotSeeds.new(company).ensure_tomorrow
    DemoPilotSeeds.new(company).ensure_tomorrow

    assert_equal 5, company.users.driver.count
    assert_equal 5, company.vehicles.count
    assert_equal 12, company.products.count
    assert company.delivery_runs.all? { |run| run.vehicle_id.present? }
    assert_equal 48, company.customers.count
    assert_equal 122, company.delivery_orders.count
    assert_equal 1, company.delivery_orders.where(import_key: "pilot:v1:previous:1").count
    assert_equal 3, company.delivery_schedules.count
    assert_equal 1, company.delivery_schedules.where(operation_kind: "visita_semanal").count
    assert_equal [ 2, 4 ], company.delivery_schedules.where(operation_kind: "pedido_semanal").order(:weekday).pluck(:weekday)
    assert_equal 5, company.delivery_runs.count
    assert_equal 60, company.delivery_orders.where(scheduled_date: company.local_date).count
    assert_equal 61, company.delivery_orders.where(scheduled_date: company.local_date + 1).count
    assert_equal 60, company.delivery_orders.where(scheduled_date: company.local_date + 1, operation_kind: "delivery").count
    assert_equal 1, company.delivery_orders.where(scheduled_date: company.local_date + 1, operation_kind: "visit").count
    assert_equal 1, company.incidents.where(source_key: "pilot:v3:manual:1").count
    assert_equal 2, company.customers.where(location_verification: "pending").count
    assert_equal 2, company.delivery_orders.where(scheduled_date: company.local_date + 1, operation_kind: "delivery",
      customer_id: company.customers.where(location_verification: "pending").select(:id)).count
    assert_equal 12, company.delivery_orders.unplanned.where(scheduled_date: company.local_date).count
    assert_equal 2, company.route_publications.where(state: "manual").count
    assert_equal 1, company.delivery_run_driver_changes.count
    assert_equal 2, company.delivery_orders.needs_attention.count
    snapshot = OperationsSnapshot.new(company: company, date: company.local_date)
    assert_equal 2, snapshot.published_runs.size
    assert_equal 3, snapshot.planning_runs.size
    assert_equal 12, snapshot.orders.count { |order| order.pending? && order.visit_id.nil? }
    assert_equal snapshot.published_runs.sum { |run| run.visits.count }, snapshot.total_stops
    assert_equal snapshot.published_runs.sum { |run| run.visits.count { |visit| !visit.pending? } }, snapshot.confirmed_stops
    assert_equal 5, company.vehicles.count
    assert_equal 60, snapshot.orders.size
    assert company.customers.all? { |customer| customer.contact.include?("coordenada sintética") }
    assert_equal 1, company.delivery_runs.where.not(declared_finished_at: nil).count
  end

  test "demo route preparation keeps execution and becomes idempotent after two verified road results" do
    previous_version = ENV["OSRM_MAP_VERSION"]
    ENV["OSRM_MAP_VERSION"] = "demo-pilot-test"
    company = Company.create!(name: "Distribuidora Demo Piloto", province: "Buenos Aires",
      depot_latitude: -34.797, depot_longitude: -58.34, routing_return_to_depot: true)
    DemoPilotSeeds.new(company).populate
    DemoPilotSeeds.new(company).ensure_previous
    statuses = company.visits.order(:id).pluck(:id, :status, :confirmed_by_id)
    client = Object.new
    client.define_singleton_method(:route) do |points|
      legs = (points.size - 1).times.map { { "distance" => 1000, "duration" => 600 } }
      geometry = points.each_cons(2).flat_map { |a, b| [ a, [ (a[0] + b[0]) / 2 + 0.0001, (a[1] + b[1]) / 2 + 0.0001 ] ] } + [ points.last ]
      { "distance" => legs.size * 1000, "duration" => legs.size * 600,
        "geometry" => { "type" => "LineString", "coordinates" => geometry }, "legs" => legs }
    end
    assert_equal 2, DemoPilotRoutes.call(company: company, client: client)
    assert_equal 0, DemoPilotRoutes.call(company: company, client: client)
    assert_equal statuses, company.visits.order(:id).pluck(:id, :status, :confirmed_by_id)
    assert company.manual_route_calculations.all? { |calculation| calculation.current_for?(calculation.delivery_run) }
    assert_equal 2, company.manual_route_calculations.count
  ensure
    ENV["OSRM_MAP_VERSION"] = previous_version
  end
end
