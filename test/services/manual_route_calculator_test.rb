require "test_helper"

class ManualRouteCalculatorTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @date = @company.local_date
    second_customer = @company.customers.create!(name: "Segundo destino", address: "Mitre 40", city: "Adrogué",
      latitude: -34.805, longitude: -58.33, location_verification: "legacy")
    orders = [ customers(:one), second_customer ].map do |customer|
      @company.delivery_orders.create!(customer: customer, scheduled_date: @date,
        delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    end
    @run = @company.delivery_runs.new(name: "Manual", scheduled_date: @date, driver: users(:driver), status: :draft,
      routing_origin: "open", routing_return_to_depot: false)
    DeliveryRunPlanner.call(company: @company, delivery_run: @run, order_ids: orders.map(&:id))
    @geometry = { "type" => "LineString", "coordinates" => [ [ -58.337029, -34.8003128 ], [ -58.335, -34.802 ], [ -58.33, -34.805 ] ] }
  end

  test "calculates current manual order without reordering and publishes the same geometry to admin and driver" do
    client = Object.new
    geometry = @geometry
    client.define_singleton_method(:route) do |points|
      raise "order changed" unless points.size == 2 && points.first[0] == -58.337029 && points.last[0] == -58.33
      { "distance" => 2200, "duration" => 420, "geometry" => geometry, "legs" => [ { "distance" => 2200, "duration" => 420 } ] }
    end
    original_order = @run.visits.pluck(:id)
    result = ManualRouteCalculator.call(run: @run, client: client)
    assert_equal original_order, @run.visits.reload.pluck(:id)
    assert_equal 2200, result["distance"]
    assert_equal @geometry, result["geometry"]
    assert_equal "manual_order_osrm", result["calculation_type"]
    calculation = @company.manual_route_calculations.create!(delivery_run: @run, fingerprint: RouteGeometryFingerprint.for(@run),
      dataset_identity: RouteOptimization::Dataset.identity, state: "ready", result: result)
    assert calculation.current_for?(@run)
    RoutePublication.use_manual!(user: users(:one), run: @run, review_key: RoutePublication.review_key(@run))
    assert_equal @geometry, DriverRouteMapData.new(run: @run.reload, visits: @run.visits.to_a).geometry
    snapshot = OperationsSnapshot.new(company: @company, date: @date)
    assert_equal @geometry, OperationsMapData.new(snapshot: snapshot).as_json[:runs].find { |row| row[:id] == @run.id }[:geometry]
    assert_operator snapshot.evaluation(snapshot.runs.find { |row| row.id == @run.id }).remaining_seconds, :>, 0
    assert_nil calculation.workday_risk_for?(@run)
    @company.update!(routing_workday_minutes: 480)
    assert calculation.current_for?(@run.reload)
    assert_equal false, calculation.workday_risk_for?(@run)
    @company.update!(routing_workday_minutes: nil)
    assert calculation.current_for?(@run.reload)
    @run.visits.last.update!(customer_address: "Dirección histórica distinta")
    assert_not calculation.current_for?(@run.reload)
    assert_nil DriverRouteMapData.new(run: @run, visits: @run.visits.to_a).geometry
  end
end
