require "test_helper"

class OperationsMapDataTest < ActiveSupport::TestCase
  setup do
    @company = companies(:one)
    @date = @company.local_date
  end

  def create_order(customer: customers(:one), date: @date)
    @company.delivery_orders.create!(customer: customer, scheduled_date: date,
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 1 } ])
  end

  test "map includes verified stops without driver GPS and excludes other companies" do
    order = create_order
    users(:driver).update!(display_color: "#2362d4")
    run = @company.delivery_runs.new(name: "Mapa", scheduled_date: @date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
    foreign = companies(:two).delivery_runs.create!(name: "Privada", scheduled_date: @date, driver: users(:other_driver), status: :assigned)
    data = OperationsMapData.new(snapshot: OperationsSnapshot.new(company: @company)).as_json
    assert_equal [ run.id ], data[:runs].map { |row| row[:id] }
    assert_equal "#2362d4", data[:runs].first[:color]
    assert_equal 1, data[:runs].first[:total_stops]
    assert_equal order.id, data[:runs].first[:stops].first[:order_ids].first
    assert data[:runs].first[:stops].first[:latitude]
    assert_empty data[:locations]
    assert_nil data[:runs].first[:geometry]
    assert_not_includes data.to_json, foreign.name
  end

  test "only an applied and unchanged OSRM geometry is exposed" do
    order = create_order
    run = @company.delivery_runs.new(name: "Calculada", scheduled_date: @date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
    geometry = { "type" => "LineString", "coordinates" => [ [ -58.337, -34.800 ], [ -58.338, -34.801 ] ] }
    @company.route_optimization_proposals.create!(delivery_run: run, requested_by: users(:one), status: "applied",
      fingerprint: "test", request_key: "test", expires_at: 1.hour.from_now, applied_at: Time.current,
      result: { "dataset_identity" => RouteOptimization::Dataset.identity, "map_fingerprint" => RouteGeometryFingerprint.for(run),
        "proposed" => { "geometry" => geometry, "finish" => 14 * 3600, "stops" => [ { "id" => run.visits.first.id, "arrival" => 13 * 3600 } ] } })
    row = OperationsMapData.new(snapshot: OperationsSnapshot.new(company: @company)).as_json[:runs].first
    assert_equal geometry, row[:geometry]
    assert_equal "14:00", Time.iso8601(row[:planned_finish_at]).in_time_zone(@company.time_zone).strftime("%H:%M")
    assert_equal "13:00", Time.iso8601(row[:stops].first[:planned_arrival_at]).in_time_zone(@company.time_zone).strftime("%H:%M")
    order.update!(service_minutes: 23)
    stale = OperationsMapData.new(snapshot: OperationsSnapshot.new(company: @company)).as_json[:runs].first
    assert_nil stale[:geometry]
    assert_nil stale[:planned_finish_at]
  end

  test "unlocated customer stays in lists without invented coordinates" do
    customer = customers(:one)
    order = create_order
    run = @company.delivery_runs.new(name: "Manual", scheduled_date: @date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
    customer.update!(latitude: nil, longitude: nil)
    stop = OperationsMapData.new(snapshot: OperationsSnapshot.new(company: @company)).as_json[:runs].first[:stops].first
    assert_nil stop[:latitude]
    assert_nil stop[:longitude]
    assert_equal [ order.id ], stop[:order_ids]
    assert_equal customer.id, stop[:customer_id]
  end

  test "historical pending stop is not labeled as a live overdue window" do
    past = @date - 1.day
    order = create_order(date: past)
    order.update!(window_start: "08:00", window_end: "09:00")
    run = @company.delivery_runs.new(name: "Histórica", scheduled_date: past, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ order.id ])
    snapshot = OperationsSnapshot.new(company: @company, date: past)
    stop = OperationsMapData.new(snapshot: snapshot).as_json[:runs].first[:stops].first
    assert_nil stop[:risk]
    assert_empty snapshot.overdue
  end
end
