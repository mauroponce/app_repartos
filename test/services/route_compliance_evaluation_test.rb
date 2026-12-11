require "test_helper"
require_relative "../test_helpers/single_route_test_helper"

class RouteComplianceEvaluationTest < ActiveSupport::TestCase
  include SingleRouteTestHelper

  setup do
    @old_version = ENV["OSRM_MAP_VERSION"]
    ENV["OSRM_MAP_VERSION"] = "compliance-test"
    @run = single_route
    @company = @run.company
    @company.update!(routing_workday_minutes: 60)
    @run.delivery_orders.each { |order| order.update!(service_minutes: 30) }
    @company.route_publications.create!(delivery_run: @run, requested_by: users(:one), state: "manual")
    @proposal = ready_single_proposal(@run)
    client = single_client
    client.define_singleton_method(:cache_identity) { RouteOptimization::Dataset.identity }
    @proposal.update!(result: RouteOptimization::Problem.new(@run, settings: @proposal.settings).calculate(client: client))
    @proposal.apply!(user: users(:one))
  end

  teardown { ENV["OSRM_MAP_VERSION"] = @old_version }

  def evaluation(now: Time.current)
    RouteComplianceEvaluation.new(run: @run.reload, proposal: @proposal.reload, now: now)
  end

  test "without GPS a viable road plan can warn of an impossible workday" do
    result = evaluation
    assert_equal "En riesgo", result.state
    assert_operator result.remaining_seconds, :>, 0
    assert_in_delta result.driving_seconds + result.service_seconds, result.remaining_seconds
    assert_operator result.waiting_seconds, :>=, 0
    assert_includes result.detail, "no se usa GPS"
  end

  test "a preferred time does not become a mandatory overdue window" do
    order = @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @company.local_date,
      preferred_time: "08:00", delivery_order_items_attributes: [ { description: "Pan", quantity: 1, unit: "pack" } ])
    day = @company.local_date
    travel_to ActiveSupport::TimeZone[@company.time_zone].local(day.year, day.month, day.day, 10) do
      snapshot = OperationsSnapshot.new(company: @company)
      assert_empty snapshot.overdue
      assert_nil snapshot.deadline(order)
      assert_includes snapshot.preferred_exceeded, order
    end
  end

  test "a finished route has no completion risk" do
    @run.visits.each do |visit|
      DriverVisitRecorder.call(user: users(:driver), visit_id: visit.id,
        attributes: { status: "completed", items: visit.delivery_items.map { |item| { id: item.id, delivered_quantity: item.planned_quantity.to_s } } })
    end
    assert_equal "Completada", evaluation.state
  end

  test "confirmed prefix reduces road work without assuming a live physical position" do
    before = evaluation.remaining_seconds
    visit = @run.reload.visits.first
    DriverVisitRecorder.call(user: users(:driver), visit_id: visit.id,
      attributes: { status: "completed", items: visit.delivery_items.map { |item| { id: item.id, delivered_quantity: item.planned_quantity.to_s } } })
    result = evaluation
    assert_operator result.remaining_seconds, :<, before
    assert_includes result.detail, "última parada confirmada"
    assert_includes result.detail, "sincronización tardía"
  end

  test "future orders and routes are not reported as overdue today" do
    future = @company.local_date + 1.day
    @company.delivery_orders.create!(customer: customers(:one), scheduled_date: future,
      window_start: "08:00", window_end: "09:00",
      delivery_order_items_attributes: [ { description: "Pan", quantity: 1, unit: "pack" } ])
    assert_empty OperationsSnapshot.new(company: @company, date: future).overdue
  end

  test "a past date is a closure review and not a current delay" do
    old_date = @company.local_date - 1.day
    past = @company.delivery_runs.create!(name: "Histórica", scheduled_date: old_date, driver: users(:driver), status: :assigned)
    past.visits.create!(company: @company, customer: customers(:one), position: 1)
    result = RouteComplianceEvaluation.new(run: past, proposal: nil, now: Time.current)
    assert_equal "No evaluable", result.state
    assert_includes result.detail, "revisá el cierre"
    assert_nil result.scenario_finish_at
  end

  test "a changed coordinate makes the saved road calculation unevaluable" do
    @run.visits.first.customer.update!(latitude: -34.78)
    assert_equal "No evaluable", evaluation.state
    assert_nil evaluation.remaining_seconds
  end
end
