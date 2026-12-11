require "test_helper"

class DailyPlanningControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  setup do
    @company = companies(:one)
    @date = @company.local_date
    @first = create_order
    @second = create_order
  end

  test "manager sees one daily map with unassigned orders and route panels" do
    sign_in_as users(:one)
    get daily_planning_path(date: @date)
    assert_response :success
    assert_select "[data-controller=daily-planning]"
    assert_select ".daily-planning-map", count: 1
    assert_select "input[name='order_ids[]']", count: 2
    assert_select "[data-daily-planning-target=mapStatus]"
    assert_select "a[href='#{operations_path(date: @date)}']"
    assert_select ".planning-date-strip a", count: 8
  end

  test "reopening a date with missing recurrences does not enqueue redundant preparation" do
    sign_in_as users(:one)
    date = @date + 7.days
    date += (2 - date.cwday) % 7
    assert_enqueued_jobs 1, only: PrepareRecurringWorkJob do
      2.times do
        get daily_planning_path(date: date)
        assert_response :success
      end
    end
    assert_equal 1, @company.recurring_preparation_requests.where(scheduled_date: date).count
  end

  test "bulk assignment creates one draft and groups compatible orders into one stop" do
    sign_in_as users(:one)
    assert_difference -> { @company.delivery_runs.count }, 1 do
      post daily_planning_assign_path, params: { date: @date, order_ids: [ @first.id, @second.id ] }
    end
    run = @company.delivery_runs.order(:id).last
    assert_redirected_to daily_planning_path(date: @date, run_id: run.id)
    assert run.draft?
    assert_nil run.driver
    assert_equal 1, run.visits.count
    assert_equal [ @first.id, @second.id ].sort, run.delivery_orders.pluck(:id).sort
  end

  test "assignment to an existing draft rejects stale revision and duplicate orders" do
    sign_in_as users(:one)
    run = @company.delivery_runs.create!(name: "Borrador", scheduled_date: @date, status: :draft)
    stale = run.updated_at.iso8601(6)
    run.update!(name: "Borrador cambiado")
    post daily_planning_assign_path, params: { date: @date, run_id: run.id, run_revision: stale, order_ids: [ @first.id ] }
    assert_redirected_to daily_planning_path(date: @date)
    assert_nil @first.reload.visit_id

    post daily_planning_assign_path, params: { date: @date, run_id: run.id, run_revision: run.reload.updated_at.iso8601(6), order_ids: [ @first.id, @first.id ] }
    assert_redirected_to daily_planning_path(date: @date, run_id: run.id)
    assert_equal run.id, @first.reload.delivery_run.id
    assert_equal 1, run.reload.delivery_orders.count
  end

  test "driver cannot read or assign and another company cannot assign orders" do
    sign_in_as users(:driver)
    get daily_planning_path
    assert_response :forbidden
    get daily_planning_status_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :forbidden
    post daily_planning_assign_path, params: { date: @date, order_ids: [ @first.id ] }
    assert_response :forbidden
    patch daily_planning_reorder_path(run_id: 123), params: { run_revision: "x", visit_ids: [] }, as: :json
    assert_response :forbidden
    delete daily_planning_remove_path(run_id: 123, order_id: @first.id), params: { run_revision: "x" }, as: :json
    assert_response :forbidden
    sign_in_as users(:two)
    post daily_planning_assign_path, params: { date: @date, order_ids: [ @first.id ] }
    assert_redirected_to daily_planning_path(date: @date)
    assert_nil @first.reload.visit_id
    foreign_run = @company.delivery_runs.create!(name: "Borrador privado", scheduled_date: @date, status: :draft)
    patch daily_planning_reorder_path(run_id: foreign_run.id), params: { run_revision: foreign_run.updated_at.iso8601(6), visit_ids: [] }, as: :json
    assert_response :not_found
  end

  test "transfer form moves selected pending order and leaves other grouped order in source" do
    sign_in_as users(:one)
    source = @company.delivery_runs.new(name: "Origen", scheduled_date: @date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: source, order_ids: [ @first.id, @second.id ])
    target = @company.delivery_runs.create!(name: "Destino", scheduled_date: @date, driver: users(:driver), status: :assigned)
    post daily_planning_transfer_path, params: { date: @date, target_run_id: target.id, target_revision: target.updated_at.iso8601(6), reason: "Rescate",
      orders: { @first.id.to_s => { selected: "1", revision: OperationsDispatch.revision(@first.reload) },
        @second.id.to_s => { revision: OperationsDispatch.revision(@second.reload) } } }
    assert_redirected_to daily_planning_path(date: @date)
    assert_equal target.id, @first.reload.delivery_run.id
    assert_equal source.id, @second.reload.delivery_run.id
  end

  test "draft stops can move by keyboard controls and an order can return to unassigned" do
    sign_in_as users(:one)
    @second.update!(window_start: "09:00", window_end: "10:00")
    run = @company.delivery_runs.new(name: "Borrador", scheduled_date: @date, status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id, @second.id ])
    visit_ids = run.visits.pluck(:id)
    revision = run.reload.updated_at.iso8601(6)
    patch daily_planning_reorder_path(run_id: run.id), params: { run_revision: revision, visit_ids: visit_ids.reverse }, as: :json
    assert_response :success
    assert_equal visit_ids.reverse, run.visits.reload.pluck(:id)

    delete daily_planning_remove_path(run_id: run.id, order_id: @first.id), params: { run_revision: revision }, as: :json
    assert_response :conflict
    assert_equal run.id, @first.reload.delivery_run.id

    delete daily_planning_remove_path(run_id: run.id, order_id: @first.id), params: { run_revision: run.reload.updated_at.iso8601(6) }, as: :json
    assert_response :success
    assert_nil @first.reload.visit_id
    assert_equal run.id, @second.reload.delivery_run.id
  end

  test "pending orders can move into a draft without publishing it" do
    sign_in_as users(:one)
    source = @company.delivery_runs.new(name: "Origen", scheduled_date: @date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: source, order_ids: [ @first.id ])
    target = @company.delivery_runs.create!(name: "Rescate en borrador", scheduled_date: @date, status: :draft)
    post daily_planning_transfer_path, params: { date: @date, target_run_id: target.id, target_revision: target.updated_at.iso8601(6), reason: "Revisar antes de publicar",
      orders: { @first.id.to_s => { selected: "1", revision: OperationsDispatch.revision(@first.reload) } } }
    assert_redirected_to daily_planning_path(date: @date)
    assert_equal target.id, @first.reload.delivery_run.id
    assert target.reload.draft?
  end

  test "daily planner keeps driver calculation and explicit publication in the same workspace" do
    sign_in_as users(:one)
    run = @company.delivery_runs.new(name: "Borrador", scheduled_date: @date, status: :draft, routing_origin: "open")
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id, @second.id ])
    get daily_planning_path(date: @date)
    assert_response :success
    assert_select "form[action='#{daily_planning_update_run_path(run_id: run.id)}']"
    assert_select "form[action='#{daily_planning_calculate_path(run_id: run.id)}']"
    assert_select "form[action='#{daily_planning_optimize_path(run_id: run.id)}']"
    assert_select "form[action='#{daily_planning_publish_path(run_id: run.id)}']"

    patch daily_planning_update_run_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6),
      delivery_run: { name: "Ruta de mañana", driver_id: users(:driver).id, planning_departure: "09:00" } }
    assert_redirected_to daily_planning_path(date: @date, run_id: run.id)
    assert_equal users(:driver).id, run.reload.driver_id
    assert_equal "09:00", run.planning_departure
    assert run.draft?

    post daily_planning_calculate_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6) }
    assert_redirected_to daily_planning_path(date: @date, run_id: run.id)
    assert_equal "queued", run.reload.manual_route_calculation.state
    assert run.draft?

    get daily_planning_status_path(date: @date), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_select "turbo-stream[action=replace][target=daily-planning-runs-list]"
    assert_select "turbo-stream[action=replace][target=daily-planning-draft-choice]"
    assert_select "turbo-stream[action=replace][target=daily-planning-transfer-controls]"
    assert_select "#daily-planning-runs-list[data-pending=true]"
    assert_match "Calculando orden actual", response.body
    version = response.headers.fetch("ETag")
    get daily_planning_status_path(date: @date), headers: { "Accept" => "text/vnd.turbo-stream.html", "If-None-Match" => version }
    assert_response :not_modified
    run.manual_route_calculation.update!(state: "failed", error_message: "OSRM sin conexión")
    get daily_planning_status_path(date: @date), headers: { "Accept" => "text/vnd.turbo-stream.html", "If-None-Match" => version }
    assert_response :success
    assert_select "#daily-planning-runs-list[data-pending=false]"
    assert_match "No calculado: OSRM sin conexión", response.body
    assert_no_match(/\d+\.\d+ km/, response.body)
    changed_version = response.headers.fetch("ETag")
    @company.update!(routing_workday_minutes: 420)
    get daily_planning_status_path(date: @date), headers: { "Accept" => "text/vnd.turbo-stream.html", "If-None-Match" => changed_version }
    assert_response :success
    customer_version = response.headers.fetch("ETag")
    @first.customer.update!(name: "Cliente renombrado")
    get daily_planning_status_path(date: @date), headers: { "Accept" => "text/vnd.turbo-stream.html", "If-None-Match" => customer_version }
    assert_response :success

    post daily_planning_publish_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6) }
    assert run.reload.draft?
    post daily_planning_publish_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6), review_key: RoutePublication.review_key(run) }
    assert_redirected_to daily_planning_path(date: @date, run_id: run.id)
    assert run.reload.assigned?
    assert_equal "manual", run.route_publication.state
  end

  test "draft accepts a company vehicle and offers an updated load list" do
    sign_in_as users(:one)
    vehicle = @company.vehicles.create!(name: "Unidad 1", license_plate: "AB123CD")
    foreign_vehicle = companies(:two).vehicles.create!(name: "Ajena")
    run = @company.delivery_runs.new(name: "Borrador", scheduled_date: @date, status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id, @second.id ])
    patch daily_planning_update_run_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6), delivery_run: { name: run.name, vehicle_id: foreign_vehicle.id } }
    assert_nil run.reload.vehicle_id
    patch daily_planning_update_run_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6), delivery_run: { name: run.name, vehicle_id: vehicle.id } }
    assert_equal vehicle.id, run.reload.vehicle_id
    get daily_planning_path(date: @date)
    assert_select ".daily-planning-load td", text: "20"
    get load_plan_delivery_run_path(run)
    assert_response :success
    assert_select "td", text: "20"
    get load_plan_delivery_run_path(run, format: :csv)
    assert_response :success
    assert_includes response.body, "Pan,pack,20.0,2"
  end

  private

  def create_order
    @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @date,
      window_start: "08:00", window_end: "09:00",
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 10 } ])
  end
end
