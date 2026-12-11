require "test_helper"

class DriverRouteMapDataTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @run = @company.delivery_runs.create!(name: "Mapa repartidor", scheduled_date: @company.local_date, driver: users(:driver), status: :assigned)
    @visit = @run.visits.create!(company: @company, customer: customers(:one), position: 1)
    @visit.delivery_items.create!(description: "Cajas", unit: "box", planned_quantity: 2)
  end

  test "only an applied current published OSRM geometry is exposed" do
    previous_version = ENV["OSRM_MAP_VERSION"]
    ENV["OSRM_MAP_VERSION"] = "driver-route-test"
    dataset = RouteOptimization::Dataset.identity
    geometry = { "type" => "LineString", "coordinates" => [ [ -58.4, -34.6 ], [ -58.41, -34.61 ] ] }
    @company.route_publications.create!(delivery_run: @run, requested_by: users(:one), state: "manual")
    proposal = @company.route_optimization_proposals.create!(delivery_run: @run, requested_by: users(:one), applied_by: users(:one),
      status: "applied", fingerprint: "test", request_key: SecureRandom.hex(16), expires_at: 1.hour.from_now, applied_at: Time.current,
      result: { "dataset_identity" => dataset, "map_fingerprint" => RouteGeometryFingerprint.for(@run),
        "proposed" => { "geometry" => geometry, "finish" => 14.hours.to_i } })
    data = DriverRouteMapData.new(run: @run.reload, visits: @run.visits.includes(:customer, :delivery_items, :delivery_orders).to_a)
    assert_equal geometry, data.geometry
    assert_equal "14:00", data.planned_finish.strftime("%H:%M")
    proposal.update!(result: proposal.result.deep_merge("proposed" => { "geometry" => { "type" => "LineString", "coordinates" => [ [ 1000, 0 ], [ 0, 0 ] ] } }))
    assert_nil DriverRouteMapData.new(run: @run.reload, visits: @run.visits.to_a).geometry
    proposal.update!(result: proposal.result.deep_merge("proposed" => { "geometry" => geometry }))
    @visit.update!(customer_address: "Dirección histórica diferente")
    assert_nil DriverRouteMapData.new(run: @run.reload, visits: @run.visits.to_a).geometry
  ensure
    ENV["OSRM_MAP_VERSION"] = previous_version
  end

  test "a stop with an unverified historical address has no invented point" do
    @visit.update!(customer_address: "Dirección anterior")
    stop = DriverRouteMapData.new(run: @run, visits: [ @visit ]).stops.fetch(0)
    assert_nil stop[:latitude]
    assert_nil stop[:longitude]
    assert_equal "Dirección anterior", stop[:address]
  end

  test "legacy published fingerprint remains valid after an audited driver change" do
    previous_version = ENV["OSRM_MAP_VERSION"]
    ENV["OSRM_MAP_VERSION"] = "legacy-map-test"
    geometry = { "type" => "LineString", "coordinates" => [ [ -58.4, -34.6 ], [ -58.41, -34.61 ] ] }
    @company.route_publications.create!(delivery_run: @run, requested_by: users(:one), state: "manual")
    old_fingerprint = RouteGeometryFingerprint.digest(@run, include_driver: true, driver_id: @run.driver_id)
    @company.route_optimization_proposals.create!(delivery_run: @run, requested_by: users(:one), applied_by: users(:one),
      status: "applied", fingerprint: "test", request_key: SecureRandom.hex(16), expires_at: 1.hour.from_now, applied_at: Time.current,
      result: { "dataset_identity" => RouteOptimization::Dataset.identity, "map_fingerprint" => old_fingerprint, "proposed" => { "geometry" => geometry } })
    replacement = @company.users.create!(name: "Suplente", email_address: "suplente@example.test", role: :driver, password: "Repartos-test-2026")
    OperationsDriverAssignment.call(user: users(:supervisor), run_id: @run.id, driver_id: replacement.id,
      assignment_version: @run.assignment_version, reason: "Reemplazo")
    assert_equal geometry, DriverRouteMapData.new(run: @run.reload, visits: @run.visits.to_a).geometry
    @visit.update!(customer_address: "Otra dirección")
    assert_nil DriverRouteMapData.new(run: @run.reload, visits: @run.visits.to_a).geometry
  ensure
    ENV["OSRM_MAP_VERSION"] = previous_version
  end
end
