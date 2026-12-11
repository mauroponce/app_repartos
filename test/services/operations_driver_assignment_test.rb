require "test_helper"
require_relative "../test_helpers/single_route_test_helper"

class OperationsDriverAssignmentTest < ActiveSupport::TestCase
  include SingleRouteTestHelper

  test "changes only the route driver, audits the decision, and rejects stale or foreign requests" do
    company = companies(:one)
    new_driver = company.users.create!(name: "Refuerzo", email_address: "refuerzo@example.test", role: :driver, password: "Repartos-test-2026")
    order = company.delivery_orders.create!(customer: customers(:one), scheduled_date: company.local_date,
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 1 } ])
    run = company.delivery_runs.new(name: "Cambio seguro", scheduled_date: company.local_date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ order.id ])
    original_visit = order.reload.visit_id
    version = run.assignment_version
    OperationsDriverAssignment.call(user: users(:supervisor), run_id: run.id, driver_id: new_driver.id, assignment_version: version, reason: "Avería")
    assert_equal new_driver.id, run.reload.driver_id
    assert_equal original_visit, order.reload.visit_id
    assert_operator run.assignment_version, :>, version
    audit = company.delivery_run_driver_changes.last
    assert_equal users(:driver).id, audit.from_driver_id
    assert_equal new_driver.id, audit.to_driver_id
    assert_equal "Avería", audit.reason
    assert_raises(ArgumentError) { OperationsDriverAssignment.call(user: users(:one), run_id: run.id, driver_id: users(:driver).id, assignment_version: version, reason: "Viejo") }
    assert_raises(ActiveRecord::RecordNotFound) { OperationsDriverAssignment.call(user: users(:one), run_id: run.id, driver_id: users(:other_driver).id, assignment_version: run.assignment_version, reason: "Ajeno") }
    assert_raises(ArgumentError) { OperationsDriverAssignment.call(user: users(:driver), run_id: run.id, driver_id: users(:driver).id, assignment_version: run.assignment_version, reason: "Sin permiso") }
  end

  test "published OSRM geometry survives reassignment while old driver loses execution access" do
    original_version = ENV["OSRM_MAP_VERSION"]
    ENV["OSRM_MAP_VERSION"] = "driver-reassignment-test"
    run = single_route
    company = run.company
    company.route_publications.create!(delivery_run: run, requested_by: users(:one), state: "manual")
    proposal = ready_single_proposal(run)
    client = single_client
    client.define_singleton_method(:cache_identity) { RouteOptimization::Dataset.identity }
    proposal.update!(result: RouteOptimization::Problem.new(run, settings: proposal.settings).calculate(client: client))
    proposal.apply!(user: users(:one))
    old_driver = users(:driver)
    replacement = company.users.create!(name: "Reemplazo", email_address: "reemplazo@example.test", role: :driver, password: "Repartos-test-2026")
    visits_before = run.visits.pluck(:id, :position)
    geometry = DriverRouteMapData.new(run: run.reload, visits: run.visits.to_a).geometry
    assert geometry
    OperationsDriverAssignment.call(user: users(:supervisor), run_id: run.id, driver_id: replacement.id,
      assignment_version: run.assignment_version, reason: "Cambio de turno")
    assert_equal visits_before, run.visits.reload.pluck(:id, :position)
    assert_equal geometry, DriverRouteMapData.new(run: run.reload, visits: run.visits.to_a).geometry
    assert_equal geometry, OperationsMapData.new(snapshot: OperationsSnapshot.new(company: company)).as_json[:runs].find { |row| row[:id] == run.id }[:geometry]
    visit = run.visits.first
    payload = { status: "completed", items: visit.delivery_items.map { |item| { id: item.id, delivered_quantity: item.planned_quantity.to_s } } }
    assert_raises(ActiveRecord::RecordNotFound) { DriverVisitRecorder.call(user: old_driver, visit_id: visit.id, attributes: payload) }
    DriverVisitRecorder.call(user: replacement, visit_id: visit.id, attributes: payload)
    assert_equal replacement.id, visit.reload.confirmed_by_id
  ensure
    ENV["OSRM_MAP_VERSION"] = original_version
  end
end
