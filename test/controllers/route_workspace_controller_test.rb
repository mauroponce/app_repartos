require "test_helper"
require_relative "../test_helpers/planning_workspace_test_helper"
require_relative "../test_helpers/single_route_test_helper"

class RouteWorkspaceControllerTest < ActionDispatch::IntegrationTest
  include SingleRouteTestHelper
  include PlanningWorkspaceTestHelper

  setup { sign_in_as users(:one) }

  test "new workspace groups twelve orders into eight visits and keeps them unpublished" do
    company = companies(:one)
    date = company.local_date + 1.day
    orders = 8.times.flat_map do |index|
      customer = company.customers.create!(name: "Plan #{index}", address: "Calle #{index}", city: "Adrogué")
      (index < 4 ? 2 : 1).times.map do
        company.delivery_orders.create!(customer: customer, scheduled_date: date,
          delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
      end
    end
    get new_delivery_run_path, params: { date: date }
    assert_redirected_to daily_planning_path(date: date, order_ids: [])
    follow_redirect!
    assert_response :success
    assert_select ".planning-stage"
    assert_select ".planning-editor", count: 1
    assert_equal 12, (planning_workspace.fetch("orders").map { |row| row.fetch("id") } & orders.map { |order| order.id.to_s }).size
    assert_difference "DeliveryRun.count", 1 do
      post delivery_runs_path, params: { delivery_run: { scheduled_date: date, driver_id: "" }, planning_action: "draft", order_ids: orders.map(&:id), ordered_order_ids: orders.map(&:id) }
      assert_response :see_other
    end
    run = company.delivery_runs.order(:id).last
    assert_equal "draft", run.status
    assert_nil run.driver
    assert_equal 12, run.delivery_orders.count
    assert_equal 8, run.visits.count
    assert_nil run.route_publication
    get daily_planning_path(date: date, run_id: run.id)
    assert_response :success
    assert_equal 8, workspace_run(run).fetch("stopCount")
    assert_equal 12, workspace_run(run).fetch("orderIds").size
  end

  test "one customer with different windows remains two stops" do
    company = companies(:one)
    date = company.local_date + 1.day
    customer = company.customers.create!(name: "Dos ventanas", address: "Uno 123", city: "Adrogué")
    orders = [ [ "09:00", "10:00" ], [ "09:00", "10:00" ], [ "11:00", "12:00" ] ].map do |start_time, end_time|
      company.delivery_orders.create!(customer: customer, scheduled_date: date, window_start: start_time, window_end: end_time,
        delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    end
    post delivery_runs_path, params: { delivery_run: { scheduled_date: date }, planning_action: "draft", order_ids: orders.map(&:id), ordered_order_ids: orders.map(&:id) }
    assert_response :see_other
    run = company.delivery_runs.order(:id).last
    assert_equal 2, run.visits.count
    assert_equal 3, run.delivery_orders.count
    assert_equal orders[0].reload.visit_id, orders[1].reload.visit_id
    assert_not_equal orders[0].visit_id, orders[2].reload.visit_id
  end

  test "date endpoint only returns unplanned orders from the requested date" do
    company = companies(:one)
    first_date = company.local_date + 1.day
    second_date = first_date + 1.day
    first = company.delivery_orders.create!(customer: customers(:one), scheduled_date: first_date, delivery_order_items_attributes: [ { description: "Uno", unit: "box", quantity: 1 } ])
    second = company.delivery_orders.create!(customer: customers(:one), scheduled_date: second_date, delivery_order_items_attributes: [ { description: "Dos", unit: "box", quantity: 1 } ])
    get daily_planning_path(date: second_date)
    assert_response :success
    assert_includes planning_workspace.fetch("orders").map { |order| order.fetch("id") }, second.id.to_s
    assert_not_includes planning_workspace.fetch("orders").map { |order| order.fetch("id") }, first.id.to_s
  end

  test "customer text is escaped in list and map data" do
    company = companies(:one)
    customer = company.customers.create!(name: "<img src=x onerror=alert(1)>", address: "Uno 123", city: "Adrogué")
    company.delivery_orders.create!(customer: customer, scheduled_date: company.local_date + 1.day,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    get new_delivery_run_path, params: { date: company.local_date + 1.day }
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_equal customer.name, planning_workspace.fetch("orders").find { |row| row.fetch("customerId") == customer.id.to_s }.fetch("name")
    assert_not_includes response.body, customer.name
  end

  test "optimize creates a draft and reviewable proposal without publication" do
    existing = single_route(status: :draft)
    ids = existing.delivery_orders.pluck(:id)
    ids.each { |id| DeliveryRunPlanner.remove(company: existing.company, delivery_run: existing, order_id: id) }
    assert_difference "DeliveryRun.count", 1 do
      post delivery_runs_path, params: { delivery_run: { scheduled_date: existing.scheduled_date, driver_id: users(:driver).id }, planning_action: "optimize", order_ids: ids, ordered_order_ids: ids, optimization: { departure: "08:00", origin: "open" } }
      assert_response :see_other
    end
    run = existing.company.delivery_runs.order(:id).last
    assert_equal "draft", run.status
    assert_equal 1, run.route_optimization_proposals.count
    assert_nil run.route_publication
    assert_redirected_to delivery_run_optimization_proposal_path(run, run.route_optimization_proposals.first)
  end

  test "manual publication requires an active driver and selected orders" do
    run = single_route(status: :draft, driver: nil)
    post manual_delivery_run_route_publication_path(run), params: { review_key: RoutePublication.review_key(run) }
    assert_equal "draft", run.reload.status
    run.update!(driver: users(:driver))
    post manual_delivery_run_route_publication_path(run), params: { review_key: RoutePublication.review_key(run.reload) }
    assert_equal "assigned", run.reload.status
    assert_equal "manual", run.route_publication.reload.state
  end

  test "legacy create and edit cannot publish a route by changing status" do
    run = single_route(status: :draft)
    orders = run.delivery_orders.to_a
    orders.each { |order| DeliveryRunPlanner.remove(company: run.company, delivery_run: run, order_id: order.id) }
    assert_no_difference "DeliveryRun.count" do
      post delivery_runs_path, params: { delivery_run: { name: "Sin revisión", scheduled_date: run.scheduled_date, driver_id: users(:driver).id, status: "assigned" }, order_ids: orders.map(&:id) }
      assert_response :unprocessable_entity
    end
    assert orders.all? { |order| order.reload.visit_id.nil? }
    post delivery_runs_path, params: { delivery_run: { name: "Revisar", scheduled_date: run.scheduled_date, driver_id: users(:driver).id, status: "draft" }, order_ids: orders.map(&:id) }
    draft = run.company.delivery_runs.find_by!(name: "Revisar")
    patch delivery_run_path(draft), params: { run_revision: draft.updated_at.iso8601(6), delivery_run: { status: "assigned" } }
    assert_response :unprocessable_entity
    assert draft.reload.draft?
    post manual_delivery_run_route_publication_path(draft), params: { review_key: RoutePublication.review_key(draft) }
    assert draft.reload.assigned?, "status=#{response.status}, location=#{response.location}, flash=#{flash.to_hash.inspect}, body=#{response.body}"
  end

  test "published driver changes require the audited operations flow" do
    run = single_route(status: :draft)
    post manual_delivery_run_route_publication_path(run), params: { review_key: RoutePublication.review_key(run) }
    replacement = run.company.users.create!(name: "Reemplazo", email_address: "replacement-legacy@example.test", role: :driver, password: "Password-test-2026")
    assert_no_difference "DeliveryRunDriverChange.count" do
      patch delivery_run_path(run), params: { run_revision: run.updated_at.iso8601(6), delivery_run: { driver_id: replacement.id } }
      assert_response :unprocessable_entity
    end
    assert_equal users(:driver), run.reload.driver
    post operations_change_driver_path(run_id: run.id), params: { driver_change: { driver_id: replacement.id, assignment_version: run.assignment_version, reason: "Cambio revisado" } }
    assert_equal replacement, run.reload.driver
    assert_equal 1, run.delivery_run_driver_changes.count
  end

  test "the legacy metadata editor rejects another administrator's stale version" do
    run = single_route(status: :draft)
    revision = run.updated_at.iso8601(6)
    run.update!(name: "Cambio concurrente")
    patch delivery_run_path(run), params: { run_revision: revision, delivery_run: { name: "Sobrescribir" } }
    assert_response :unprocessable_entity
    assert_match "cambió en otra sesión", response.body
    assert_equal "Cambio concurrente", run.reload.name
  end

  test "draft keeps the departure setting and manual planning works without OSRM" do
    company = companies(:one)
    date = company.local_date + 1.day
    order = company.delivery_orders.create!(customer: customers(:one), scheduled_date: date, delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    post delivery_runs_path, params: { delivery_run: { scheduled_date: date }, planning_action: "draft", order_ids: [ order.id ], ordered_order_ids: [ order.id ], optimization: { departure: "09:30", origin: "open" } }
    assert_response :see_other
    run = company.delivery_runs.order(:id).last
    assert_equal "09:30", run.planning_departure
    assert_equal "open", run.routing_origin
    assert_equal "draft", run.status
    assert_equal 1, run.delivery_orders.count
    get daily_planning_path(date: date, run_id: run.id)
    assert_equal "09:30", workspace_run(run).fetch("departure")
  end

  test "missing verified location rejects optimization without creating a ghost run" do
    company = companies(:one)
    date = company.local_date + 1.day
    customer = company.customers.create!(name: "Sin ubicación", address: "Uno 123", city: "Adrogué")
    order = company.delivery_orders.create!(customer: customer, scheduled_date: date,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    assert_no_difference "DeliveryRun.count" do
      post delivery_runs_path, params: { delivery_run: { scheduled_date: date }, planning_action: "optimize", order_ids: [ order.id ], ordered_order_ids: [ order.id ] }
      assert_response :unprocessable_entity
    end
    assert_nil order.reload.visit_id
    post delivery_runs_path, params: { delivery_run: { scheduled_date: date }, planning_action: "draft", order_ids: [ order.id ], ordered_order_ids: [ order.id ] }
    assert_response :see_other
    assert_equal "draft", company.delivery_runs.order(:id).last.status
  end

  test "daily planner identifies a current proposal and invalidates it after an input change" do
    run = single_route(status: :draft)
    proposal = ready_single_proposal(run)
    assert RouteOptimization::Readiness.new(run: run, proposal: proposal).current?
    get daily_planning_path(date: run.scheduled_date, run_id: run.id)
    assert_response :success
    assert workspace_run(run).dig("proposal", "current")
    assert_equal proposal.id, workspace_run(run).dig("proposal", "id")
    run.update!(driver: nil)
    assert_not RouteOptimization::Readiness.new(run: run.reload, proposal: proposal).current?
    get daily_planning_path(date: run.scheduled_date, run_id: run.id)
    assert_response :success
    assert_not workspace_run(run).dig("proposal", "current")
    assert_nil workspace_run(run).dig("proposal", "result")
  end

  test "saving a revised draft cancels an older automatic publication" do
    run = single_route(status: :draft)
    publication = RoutePublication.request!(user: users(:one), run: run)
    patch daily_planning_update_run_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6), delivery_run: { name: "Revisada", driver_id: users(:driver).id } }
    assert_response :see_other
    assert_equal "draft", run.reload.status
    assert_equal "manual", publication.reload.state
    PrepareRoutePublicationJob.perform_now(run.company_id, run.id)
    assert_equal "draft", run.reload.status
    assert_equal "manual", publication.reload.state
  end

  test "manual publication rejects a stale reviewed snapshot" do
    run = single_route(status: :draft)
    token = RoutePublication.review_key(run)
    run.update!(name: "Cambio de otra sesión")
    post manual_delivery_run_route_publication_path(run), params: { review_key: token }
    assert_redirected_to delivery_run_path(run)
    assert_equal "draft", run.reload.status
    assert_nil run.route_publication
  end
end
