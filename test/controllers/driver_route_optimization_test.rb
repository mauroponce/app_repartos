require "test_helper"
require_relative "../test_helpers/planning_workspace_test_helper"

class DriverRouteOptimizationTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PlanningWorkspaceTestHelper

  setup do
    @company = companies(:one)
    @date = @company.local_date
    @driver = users(:driver)
    @profile = @company.driver_profiles.create!(name: "Juan Repartidor", name_key: "juan repartidor", user: @driver)
    @orphan = @company.driver_profiles.create!(name: "Juan Repartidor", name_key: "juan importado")
    sign_in_as users(:one)
  end

  test "driver view classifies only linked work and groups compatible records" do
    linked = order(profile: @profile)
    visit = order(profile: @profile, kind: "visit")
    orphan = order(profile: @orphan)
    without = order
    tomorrow = order(profile: @profile, date: @date + 1)
    foreign = companies(:two).delivery_orders.create!(customer: customers(:other_company), scheduled_date: @date,
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 1 } ])

    get daily_planning_path(date: @date, driver_id: @driver.id)
    assert_response :success
    assert_equal [ linked.id.to_s, visit.id.to_s ], initial_order_ids
    available = planning_workspace.fetch("orders").map { |row| row.fetch("id") }
    assert_includes available, orphan.id.to_s
    assert_includes available, without.id.to_s
    assert_not_includes available, tomorrow.id.to_s
    assert_not_includes available, foreign.id.to_s
    assert_select ".planning-stop", count: 1
    assert_select "#planning-driver", count: 1

    snapshot = OperationsSnapshot.new(company: @company, date: @date)
    work = DriverRouteWork.new(snapshot: snapshot, driver: @driver)
    assert_equal 1, work.stop_count(run: nil, orders: [ linked, visit ])
    visit.update!(window_start: "10:00", window_end: "11:00")
    assert_equal 2, work.stop_count(run: nil, orders: [ linked, visit ])
  end

  test "driver draft inherits depot return only while its value is nil" do
    @company.update!(depot_latitude: -34.8, depot_longitude: -58.34, routing_return_to_depot: true)
    selected = order(profile: @profile)
    run = @company.delivery_runs.create!(name: "Vuelta heredada", scheduled_date: @date, status: :draft,
      driver: @driver, routing_origin: "company", routing_return_to_depot: nil)

    get daily_planning_path(date: @date, driver_id: @driver.id)
    assert workspace_run(run).fetch("returnToDepot")
    assert_equal "company", workspace_run(run).fetch("origin")
    assert run.effective_return_to_depot

    post daily_planning_optimize_driver_path, params: { date: @date.iso8601, driver_id: @driver.id, run_id: run.id,
      run_revision: run.updated_at.iso8601(6), order_ids: [ selected.id ],
      optimization: { origin: "depot", departure: "08:00", return_to_depot: "1" } }
    assert_equal true, run.reload.routing_return_to_depot

    run.update!(routing_return_to_depot: false)
    get daily_planning_path(date: @date, driver_id: @driver.id)
    assert_not workspace_run(run).fetch("returnToDepot")
    assert_equal run.id.to_s, workspace_run(run).fetch("id")
    assert_not run.effective_return_to_depot

    run.update!(routing_origin: "open", routing_return_to_depot: nil)
    assert_not run.effective_return_to_depot
  end

  test "a driver link never adds its suggestions to another drivers sole draft" do
    other = @company.users.create!(name: "Otra persona", email_address: "planning-other@example.test", role: :driver, password: "Planning-test-2026")
    profile = @company.driver_profiles.create!(name: "Otra", name_key: "otra", user: other)
    own_order = order(profile: @profile)
    extra = order(profile: profile)
    run = @company.delivery_runs.new(name: "Vuelta guardada", scheduled_date: @date, status: :draft, driver: @driver)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ own_order.id ])
    assert_no_difference -> { @company.delivery_runs.count } do
      get daily_planning_path(date: @date, driver_id: other.id)
      assert_select "[data-initial-run=''][data-initial-driver='#{other.id}']", count: 1
      assert_equal [ extra.id.to_s ], initial_order_ids
      get daily_planning_path(date: @date, run_id: run.id, driver_id: other.id)
      assert_select "[data-initial-run='#{run.id}'][data-initial-driver='#{@driver.id}']", count: 1
      assert_equal [ own_order.id.to_s ], initial_order_ids
    end
    assert_nil extra.reload.visit_id
  end

  test "selection status explains a consumed order within the current company" do
    selected = order(profile: @profile)
    run = @company.delivery_runs.new(name: "Otra vuelta", scheduled_date: @date, status: :draft, driver: @driver)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ selected.id ])
    foreign = companies(:two).delivery_orders.create!(customer: customers(:other_company), scheduled_date: @date,
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 1 } ])

    get daily_planning_selection_status_path, params: { date: @date.iso8601, ids: [ selected.id, foreign.id ] }, as: :json
    assert_response :success
    assert_match(/Otra vuelta/, response.parsed_body.first.fetch("reason"))
    assert_nil response.parsed_body.second.fetch("name")
    assert_no_match(/#{foreign.customer.name}/, response.body)
  end

  test "seven records including a visit form six stops and retain every order" do
    orders = [ order(profile: @profile), order(profile: @profile, kind: "visit") ]
    5.times do |index|
      customer = @company.customers.create!(name: "Cliente #{index}", address: "Calle #{index}", city: "Adrogué")
      orders << order(profile: @profile, customer: customer)
    end
    work = DriverRouteWork.new(snapshot: OperationsSnapshot.new(company: @company, date: @date), driver: @driver)
    assert_equal({ deliveries: 6, visits: 1 }, work.counts(orders))
    assert_equal 6, work.stop_count(run: nil, orders: orders)
    run = @company.delivery_runs.new(name: "Seis paradas", scheduled_date: @date, status: :draft, driver: @driver)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: orders.map(&:id))
    assert_equal 6, run.visits.count
    assert_equal orders.map(&:id).sort, run.delivery_orders.pluck(:id).sort
    DeliveryRunPlanner.remove(company: @company, delivery_run: run, order_id: orders.second.id)
    orders.second.update!(window_start: "10:00", window_end: "11:00")
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ orders.second.id ])
    assert_equal 7, work.stop_count(run: nil, orders: orders)
    assert_equal 7, run.visits.count
    assert_equal orders.map(&:id).sort, run.delivery_orders.pluck(:id).sort
  end

  test "preparation saves one draft and requests a proposal once for a repeated key" do
    first = order(profile: @profile)
    second = order(profile: @profile, kind: "visit")
    second.update!(window_start: "10:00", window_end: "11:00")
    key = SecureRandom.uuid
    payload = { date: @date.iso8601, driver_id: @driver.id, generation_key: key,
      order_ids: [ first.id, second.id ], optimization: { origin: "open", departure: "09:00", return_to_depot: "0" } }

    assert_enqueued_jobs 1, only: OptimizeDeliveryRunJob do
      post daily_planning_optimize_driver_path, params: payload
    end
    run = @company.delivery_runs.find_by!(generation_key: key)
    assert_equal @driver.id, run.driver_id
    assert_equal "09:00", run.planning_departure
    assert_equal 2, run.visits.count
    assert_equal [ first.id, second.id ].sort, run.delivery_orders.pluck(:id).sort
    assert_equal 1, run.route_optimization_proposals.count

    post daily_planning_optimize_driver_path, params: payload
    assert_equal 1, @company.delivery_runs.where(generation_key: key).count
    assert_equal 1, run.route_optimization_proposals.count
  end

  test "one open stop is kept for manual review without a road calculation" do
    visit = order(profile: @profile, kind: "visit")
    key = SecureRandom.uuid
    assert_no_enqueued_jobs only: [ OptimizeDeliveryRunJob, CalculateManualRouteJob ] do
      post daily_planning_optimize_driver_path, params: { date: @date.iso8601, driver_id: @driver.id,
        generation_key: key, order_ids: [ visit.id ], optimization: { origin: "open", departure: "08:00", return_to_depot: "0" } }
    end
    run = @company.delivery_runs.find_by!(generation_key: key)
    assert_equal "draft", run.status
    assert_equal 1, run.visits.count
    assert_equal 0, run.route_optimization_proposals.count
    assert_match(/sin calcular/, flash[:notice])
  end

  test "choosing one of two drafts does not merge the other round" do
    first = order(profile: @profile)
    second_customer = @company.customers.create!(name: "Segunda vuelta", address: "Calle 2", city: "Adrogué")
    second = order(profile: @profile, customer: second_customer)
    extra = order(profile: @profile, kind: "visit")
    early = @company.delivery_runs.new(name: "Primera", scheduled_date: @date, status: :draft, driver: @driver)
    late = @company.delivery_runs.new(name: "Segunda", scheduled_date: @date, status: :draft, driver: @driver)
    DeliveryRunPlanner.call(company: @company, delivery_run: early, order_ids: [ first.id ])
    DeliveryRunPlanner.call(company: @company, delivery_run: late, order_ids: [ second.id ])
    late_ids = late.visits.pluck(:id)

    get daily_planning_path(date: @date, driver_id: @driver.id)
    assert_equal [ early.id.to_s, late.id.to_s ], planning_workspace.fetch("runs").map { |row| row.fetch("id") }
    assert_empty css_select("[data-initial-run]").sole["data-initial-run"]
    assert_empty initial_order_ids
    post daily_planning_optimize_driver_path, params: { date: @date.iso8601, driver_id: @driver.id,
      run_id: early.id, run_revision: early.reload.updated_at.iso8601(6), order_ids: [ extra.id ],
      optimization: { origin: "open", departure: "08:00", return_to_depot: "0" } }
    assert_equal early.id, extra.reload.delivery_run.id
    assert_equal late_ids, late.visits.reload.pluck(:id)
    assert_equal [ second.id ], late.delivery_orders.pluck(:id)
    assert_equal 2, @company.delivery_runs.where(driver: @driver, scheduled_date: @date).count
  end

  test "one hundred and one distinct stops are rejected without truncating or creating a run" do
    now = Time.current
    rows = 101.times.map do |index|
      { company_id: @company.id, customer_id: customers(:one).id, scheduled_date: @date,
        customer_name: customers(:one).name, customer_address: [ customers(:one).address, customers(:one).city ].join(", "),
        status: "pending", operation_kind: "visit", load_units: 0, service_minutes: 10,
        preferred_time: Time.zone.parse("08:00") + index.minutes, created_at: now, updated_at: now }
    end
    @company.delivery_orders.insert_all!(rows)
    ids = @company.delivery_orders.where(scheduled_date: @date).pluck(:id)
    assert_equal 101, ids.size
    assert_no_difference "@company.delivery_runs.count" do
      post daily_planning_optimize_driver_path, params: { date: @date.iso8601, driver_id: @driver.id,
        generation_key: SecureRandom.uuid, order_ids: ids,
        optimization: { origin: "open", departure: "08:00", return_to_depot: "0" } }
    end
    assert_match(/101 paradas/, flash[:alert])
    assert_equal 101, @company.delivery_orders.where(id: ids, visit_id: nil).count
  end

  test "stale destination and foreign work never change a draft" do
    run = @company.delivery_runs.create!(name: "Mañana", scheduled_date: @date, status: :draft, driver: @driver)
    stale = run.updated_at.iso8601(6)
    run.update!(name: "Mañana revisada")
    local = order(profile: @profile)
    post daily_planning_optimize_driver_path, params: { date: @date.iso8601, driver_id: @driver.id,
      run_id: run.id, run_revision: stale, order_ids: [ local.id ], optimization: { origin: "open", departure: "08:00" } }
    assert_nil local.reload.visit_id
    assert_equal 0, run.route_optimization_proposals.count

    foreign = companies(:two).delivery_orders.create!(customer: customers(:other_company), scheduled_date: @date,
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 1 } ])
    post daily_planning_optimize_driver_path, params: { date: @date.iso8601, driver_id: @driver.id,
      run_id: run.id, run_revision: run.reload.updated_at.iso8601(6), order_ids: [ foreign.id ], optimization: { origin: "open", departure: "08:00" } }
    assert_equal 0, run.visits.count
    assert_equal 0, run.route_optimization_proposals.count
  end

  private

  def order(profile: nil, kind: "delivery", date: @date, customer: customers(:one))
    attributes = { customer: customer, driver_profile: profile, scheduled_date: date, operation_kind: kind }
    if kind == "visit"
      attributes[:load_units] = 0
    else
      attributes[:delivery_order_items_attributes] = [ { description: "Pan", unit: "pack", quantity: 1 } ]
    end
    @company.delivery_orders.create!(attributes)
  end
end
