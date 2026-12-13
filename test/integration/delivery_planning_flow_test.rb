require "test_helper"
require_relative "../test_helpers/planning_workspace_test_helper"

class DeliveryPlanningFlowTest < ActionDispatch::IntegrationTest
  include PlanningWorkspaceTestHelper
  setup { sign_in_as users(:one) }

  test "scenario A generate select organize assign and complete partial execution" do
    post generate_delivery_orders_path, params: { date: "2026-11-17" }
    order = companies(:one).delivery_orders.last
    assert order.pending?
    assert_nil order.visit
    get new_delivery_run_path, params: { order_ids: [ order.id ] }
    assert_response :see_other
    assert_redirected_to daily_planning_path(date: order.scheduled_date, order_ids: [ order.id ])
    follow_redirect!
    assert_response :success
    assert_select ".planning-stage"
    assert_select ".planning-editor", count: 1
    assert_includes initial_order_ids, order.id.to_s
    post delivery_runs_path, params: { delivery_run: { name: "Zona Sur", scheduled_date: "2026-11-17", driver_id: users(:driver).id, status: "draft" }, order_ids: [ order.id ], ordered_order_ids: [ order.id ] }
    run = companies(:one).delivery_runs.last
    assert_redirected_to delivery_run_path(run)
    assert run.draft?
    post manual_delivery_run_route_publication_path(run), params: { review_key: RoutePublication.review_key(run) }
    assert_redirected_to delivery_run_path(run)
    assert run.reload.assigned?
    assert_equal users(:driver), run.driver
    assert_equal 1, run.delivery_orders.count
    assert_equal 1, run.visits.count
    assert_equal 1, run.visits.first.delivery_items.count
    assert_equal run.id, order.reload.visit.delivery_run_id
    follow_redirect!
    assert_select "a[href=?]", delivery_order_path(order)
    get available_delivery_runs_path, params: { date: "2026-11-17" }
    assert_select "input[name='order_ids[]']", count: 0
    visit = run.visits.first
    item = visit.delivery_items.first
    patch delivery_run_visit_path(run, visit), params: { visit: { status: "completed", delivery_items_attributes: [ { id: item.id, delivered_quantity: "18", planned_quantity: "1000" } ] } }
    assert_redirected_to delivery_run_path(run)
    assert_equal 20, item.reload.planned_quantity
    assert_equal 18, item.delivered_quantity
    assert_equal 20, order.delivery_order_items.first.quantity
    assert_equal 20, delivery_schedule_items(:bread).reload.quantity
    get delivery_order_path(order)
    assert_select "td", text: "18"
    assert_select "td", text: "-2"
    assert order.reload.needs_attention?
    assert_no_difference [ "DeliveryRun.count", "Visit.count", "DeliveryItem.count" ] do
      post delivery_runs_path, params: { delivery_run: { name: "Duplicada", scheduled_date: "2026-11-17" }, order_ids: [ order.id ] }
      assert_response :unprocessable_entity
    end
    patch delivery_run_visit_path(run, visit), params: { visit: { status: "pending", delivery_items_attributes: [ { id: item.id, delivered_quantity: "0" } ] } }
    assert_response :unprocessable_entity
    assert_equal 18, item.reload.delivered_quantity
  end

  test "bulk selection explains incompatible dates instead of silently dropping deliveries" do
    first = DeliveryOrderGenerator.call(company: companies(:one), date: "2026-11-17").first
    second = DeliveryOrderGenerator.call(company: companies(:one), date: "2026-11-24").first
    get new_delivery_run_path, params: { order_ids: [ first.id, second.id ] }
    assert_redirected_to delivery_orders_path
    follow_redirect!
    assert_select "[role=alert]", text: /misma fecha/
  end

  test "legacy structural edits advance revisions and reject a second manager's stale form" do
    company = companies(:one)
    date = company.local_date + 1
    orders = [ "09:00", "11:00" ].map do |time|
      company.delivery_orders.create!(customer: customers(:one), scheduled_date: date, preferred_time: time,
        delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    end
    run = company.delivery_runs.create!(name: "Borrador", scheduled_date: date, status: :draft)
    initial = run.updated_at.iso8601(6)

    post add_orders_delivery_run_path(run), params: { order_ids: orders.map(&:id), run_revision: initial }
    assert_redirected_to delivery_run_path(run)
    assert_not_equal initial, run.reload.updated_at.iso8601(6)
    assert_equal 2, run.visits.count
    patch delivery_run_path(run), params: { run_revision: initial, delivery_run: { name: "Edición obsoleta" } }
    assert_response :unprocessable_entity
    assert_equal "Borrador", run.reload.name
    post delivery_run_visits_path(run), params: { run_revision: initial, visit: { customer_id: customers(:one).id } }
    assert_response :unprocessable_entity
    assert_equal 2, run.visits.count

    before_reorder = run.updated_at.iso8601(6)
    ids = run.visits.pluck(:id)
    patch reorder_delivery_run_path(run), params: { visit_ids: ids.reverse, run_revision: before_reorder }
    assert_redirected_to delivery_run_path(run)
    assert_not_equal before_reorder, run.reload.updated_at.iso8601(6)
    assert_equal ids.reverse, run.visits.reload.pluck(:id)
    patch delivery_run_visit_path(run, ids.first), params: { run_revision: before_reorder, visit: { position: 3 } }
    assert_response :unprocessable_entity
    assert_equal ids.reverse, run.visits.reload.pluck(:id)
    delete remove_order_delivery_run_path(run, order_id: orders.first.id), params: { run_revision: before_reorder }
    assert_equal run.id, orders.first.reload.delivery_run.id

    before_remove = run.updated_at.iso8601(6)
    delete remove_order_delivery_run_path(run, order_id: orders.first.id), params: { run_revision: before_remove }
    assert_redirected_to delivery_run_path(run)
    assert_not_equal before_remove, run.reload.updated_at.iso8601(6)
    assert_nil orders.first.reload.visit_id
  end

  test "route endpoints add remove reorder filter and validate dates and tenants" do
    orders = DeliveryOrderGenerator.call(company: companies(:one), date: "2026-11-17")
    run = companies(:one).delivery_runs.create!(name: "Sur", scheduled_date: "2026-11-17")
    post add_orders_delivery_run_path(run), params: { order_ids: orders.map(&:id), run_revision: run.updated_at.iso8601(6) }
    assert_redirected_to delivery_run_path(run)
    visit = run.visits.first
    post delivery_run_visits_path(run), params: { run_revision: run.reload.updated_at.iso8601(6), visit: { customer_id: customers(:one).id, position: 2 } }
    assert_redirected_to delivery_run_path(run)
    manual = run.visits.last
    patch reorder_delivery_run_path(run), params: { visit_ids: [ manual.id, visit.id ], run_revision: run.reload.updated_at.iso8601(6) }
    assert_equal [ manual.id, visit.id ], run.visits.reload.pluck(:id)
    patch delivery_run_path(run), params: { run_revision: run.reload.updated_at.iso8601(6), delivery_run: { driver_id: users(:driver).id } }
    post manual_delivery_run_route_publication_path(run), params: { review_key: RoutePublication.review_key(run.reload) }
    assert_equal users(:driver), run.reload.driver
    get delivery_runs_path, params: { date: "2026-11-17", driver_id: users(:driver).id, status: "assigned" }
    assert_select ".entity-card", count: 1
    get delivery_runs_path, params: { status: "completed" }
    assert_select ".entity-card", count: 0
    patch delivery_run_path(run), params: { run_revision: run.updated_at.iso8601(6), delivery_run: { scheduled_date: "2026-11-18" } }
    assert_response :unprocessable_entity
    delete remove_order_delivery_run_path(run, order_id: orders.first.id), params: { run_revision: run.reload.updated_at.iso8601(6) }
    assert_redirected_to delivery_run_path(run)
    assert_equal visit.id, orders.first.reload.visit_id
    assert_equal [ manual.id, visit.id ], run.visits.reload.pluck(:id)
    pending = companies(:one).delivery_orders.create!(customer: customers(:one), scheduled_date: run.scheduled_date,
      delivery_order_items_attributes: [ { description: "Extra", unit: "box", quantity: 1 } ])
    post add_orders_delivery_run_path(run), params: { order_ids: [ pending.id ], run_revision: run.reload.updated_at.iso8601(6) }
    assert_nil pending.reload.visit_id
    patch reorder_delivery_run_path(run), params: { visit_ids: [ visit.id, manual.id ], run_revision: run.reload.updated_at.iso8601(6) }
    assert_equal [ manual.id, visit.id ], run.visits.reload.pluck(:id)
    foreign = DeliveryOrderGenerator.call(company: companies(:two), date: "2026-11-16").first
    draft = companies(:one).delivery_runs.create!(name: "Otra hoja", scheduled_date: "2026-11-17", status: :draft)
    post add_orders_delivery_run_path(draft), params: { order_ids: [ foreign.id ], run_revision: draft.updated_at.iso8601(6) }
    assert_response :not_found
  end
end
