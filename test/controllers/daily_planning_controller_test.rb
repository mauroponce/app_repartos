require "test_helper"
require_relative "../test_helpers/planning_workspace_test_helper"

class DailyPlanningControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PlanningWorkspaceTestHelper
  setup do
    @company = companies(:one)
    # Fixture schedules recur on Tuesday and Friday; use a stable empty day.
    @date = @company.local_date + ((3 - @company.local_date.cwday) % 7)
    @first = create_order
    @second = create_order
  end

  test "manager sees one daily map with unassigned orders and route panels" do
    sign_in_as users(:one)
    get daily_planning_path(date: @date)
    assert_response :success
    assert_select "[data-controller=daily-planning]"
    assert_select ".planning-map", count: 1
    assert_select ".planning-editor", count: 1
    assert_select "#planning-driver", count: 1
    assert_equal [ @first.id.to_s, @second.id.to_s ], planning_workspace.fetch("orders").map { |order| order.fetch("id") }
    assert_select "#planning-driver-work, .planning-steps, .planning-single-actions, .daily-planning-grid", count: 0
    assert_select "[data-daily-planning-target=mapStatus]"
    assert_select ".modTabs a[href^='#{operations_path}']", text: /Seguir/
    assert_select ".dayctrl a", count: 2
  end

  test "empty date starts from a bounded list of active customers" do
    @first.update!(scheduled_date: @date + 1)
    @second.update!(scheduled_date: @date + 1)
    sign_in_as users(:one)
    get daily_planning_path(date: @date)
    assert_response :success
    assert_empty planning_workspace.fetch("orders")
    assert_select ".planning-empty h2", text: /¿A quién vas a visitar\?/
    assert_includes planning_workspace.fetch("starterCustomerIds"), customers(:one).id
    assert_not_includes planning_workspace.fetch("starterCustomerIds"), customers(:inactive).id
    assert_operator planning_workspace.fetch("starterCustomerIds").size, :<=, 8
    assert_empty planning_workspace.fetch("runs")
  end

  test "exactly one free unlinked order is prepared locally without creating or assigning a run" do
    @second.update!(scheduled_date: @date + 1)
    sign_in_as users(:one)
    assert_no_difference -> { @company.delivery_runs.count } do
      get daily_planning_path(date: @date)
    end
    assert_equal [ @first.id.to_s ], initial_order_ids
    assert_select ".planning-stop", count: 1
    assert_select ".planning-stop input[type=checkbox]", count: 0
    assert_nil @first.reload.visit_id
    assert_select ".planning-single-actions", count: 0
    profile = @company.driver_profiles.create!(name: "Sin asociar", name_key: "sin asociar")
    @first.update!(driver_profile: profile)
    get daily_planning_path(date: @date)
    assert_empty initial_order_ids
    @first.update!(driver_profile: nil)
    create_order
    get daily_planning_path(date: @date)
    assert_empty initial_order_ids
    assert_select ".planning-single-actions", count: 0
  end

  test "a single saved stop offers manual calculation without order optimization" do
    @company.update!(depot_latitude: -34.8, depot_longitude: -58.34)
    run = @company.delivery_runs.new(name: "Una parada", scheduled_date: @date, status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id ])
    sign_in_as users(:one)
    get daily_planning_path(date: @date)
    assert_equal 1, workspace_run(run).fetch("stopCount")
    assert_equal "company", workspace_run(run).fetch("origin")
    assert_select ".planning-editor", count: 1
    run.update!(routing_origin: "open")
    get daily_planning_path(date: @date)
    assert_equal "open", workspace_run(run).fetch("origin")
    assert_not workspace_run(run).fetch("returnToDepot")
  end

  test "a 60 order date keeps the list and bulk assignment controls" do
    58.times { create_order }
    sign_in_as users(:one)
    get daily_planning_path(date: @date)
    assert_response :success
    assert_equal 60, planning_workspace.fetch("orders").count
    assert_select ".planning-editor", count: 1
    assert_select ".planning-single-actions", count: 0
    assert_select "button[data-action='daily-planning#selectVisible']"
    assert_select "button[data-action='daily-planning#openRoutes']"
  end

  test "opening a date prepares missing recurrences before rendering and stays idempotent" do
    sign_in_as users(:one)
    date = @date + 7.days
    date += (2 - date.cwday) % 7
    expected = @company.delivery_schedules.applicable_on(date).count
    assert_no_enqueued_jobs only: PrepareRecurringWorkJob do
      2.times do
        get daily_planning_path(date: date)
        assert_response :success
        assert_operator planning_workspace.fetch("orders").count, :>=, expected
      end
    end
    assert_equal 0, @company.recurring_preparation_requests.where(scheduled_date: date).count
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

  test "adding an order advances the draft revision before another manager edits it" do
    sign_in_as users(:one)
    run = @company.delivery_runs.create!(name: "Borrador compartido", scheduled_date: @date, status: :draft)
    old_revision = run.updated_at.iso8601(6)

    post daily_planning_assign_path, params: { date: @date, run_id: run.id, run_revision: old_revision, order_ids: [ @first.id ] }
    assert_redirected_to daily_planning_path(date: @date, run_id: run.id)
    assert_not_equal old_revision, run.reload.updated_at.iso8601(6)

    patch daily_planning_update_run_path(run_id: run.id), params: { date: @date, run_revision: old_revision,
      delivery_run: { name: "Nombre de otra sesión" } }
    assert_redirected_to daily_planning_path(date: @date)
    assert_equal "Borrador compartido", run.reload.name
  end

  test "date counters refresh when another day gains orders and a route changes state" do
    sign_in_as users(:one)
    tomorrow = @date + 1
    get daily_planning_path(date: @date)
    assert_response :success
    etag = css_select(".daily-planning").first["data-daily-planning-status-etag-value"]

    orders = 3.times.map { create_order(scheduled_date: tomorrow) }
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => etag }
    assert_response :success
    assert_equal 3, planning_workspace.dig("dateCounts", "orders", tomorrow.iso8601)
    assert_equal 3, planning_workspace.dig("dateCounts", "unassigned", tomorrow.iso8601)
    changed_etag = response.headers.fetch("ETag")

    run = @company.delivery_runs.new(name: "Ruta de mañana", scheduled_date: tomorrow, driver: users(:driver), status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ orders.first.id ])
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => changed_etag }
    assert_response :success
    assert_equal 2, planning_workspace.dig("dateCounts", "unassigned", tomorrow.iso8601)
    assert_equal 1, planning_workspace.dig("dateCounts", "drafts", tomorrow.iso8601)
    assert_nil planning_workspace.dig("dateCounts", "published", tomorrow.iso8601)

    RoutePublication.use_manual!(user: users(:one), run: run, review_key: RoutePublication.review_key(run.reload))
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json" }
    assert_response :success
    assert_nil planning_workspace.dig("dateCounts", "drafts", tomorrow.iso8601)
    assert_equal 1, planning_workspace.dig("dateCounts", "published", tomorrow.iso8601)
  end

  test "package edit changes only one dated delivery and preserves its merchandise" do
    sign_in_as users(:one)
    next_order = create_order(scheduled_date: @date + 1)
    items = @first.delivery_order_items.pluck(:description, :quantity, :unit)
    original_count = @company.delivery_orders.count

    patch daily_planning_update_packages_path(order_id: @first.id), params: {
      order_revision: @first.updated_at.iso8601(6), package_count: 7 }, as: :json

    assert_response :success
    assert_equal 7, @first.reload.package_count
    assert_nil next_order.reload.package_count
    assert_equal items, @first.delivery_order_items.pluck(:description, :quantity, :unit)
    assert_equal original_count, @company.delivery_orders.count
    assert_match(/solo para el/, response.parsed_body.fetch("message"))

    patch daily_planning_update_packages_path(order_id: @first.id), params: {
      order_revision: @first.updated_at.iso8601(6), package_count: 8 }, as: :json
    assert_response :success
    assert_equal original_count, @company.delivery_orders.count
  end

  test "package edit rejects stale revisions, invalid counts and another company" do
    sign_in_as users(:one)
    revision = @first.updated_at.iso8601(6)
    @first.update!(package_count: 2)
    [ [ revision, 3 ], [ @first.updated_at.iso8601(6), 0 ], [ @first.updated_at.iso8601(6), "3.5" ] ].each do |stale_or_current, count|
      patch daily_planning_update_packages_path(order_id: @first.id), params: {
        order_revision: stale_or_current, package_count: count }, as: :json
      assert_response :conflict
      assert_equal 2, @first.reload.package_count
    end
    other = companies(:two).delivery_orders.create!(customer: customers(:other_company), scheduled_date: @date,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    patch daily_planning_update_packages_path(order_id: other.id), params: {
      order_revision: other.updated_at.iso8601(6), package_count: 4 }, as: :json
    assert_response :conflict
  end

  test "package edit rolls back excess capacity and rejects a published route" do
    @company.update!(vehicles_enabled: true, capacity_control_enabled: true)
    vehicle = @company.vehicles.create!(name: "Kangoo", kind: "van", package_capacity: 5)
    @first.update!(package_count: 2)
    @second.update!(package_count: 2)
    run = @company.delivery_runs.new(name: "Carga controlada", scheduled_date: @date,
      driver: users(:driver), vehicle: vehicle, status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id, @second.id ])
    sign_in_as users(:one)
    revision = @first.reload.updated_at.iso8601(6)
    run_revision = run.reload.updated_at.iso8601(6)

    patch daily_planning_update_packages_path(order_id: @first.id), params: {
      order_revision: revision, package_count: 4 }, as: :json
    assert_response :conflict
    assert_equal 2, @first.reload.package_count
    assert_equal run_revision, run.reload.updated_at.iso8601(6)

    patch daily_planning_update_packages_path(order_id: @first.id), params: {
      order_revision: revision, package_count: 3 }, as: :json
    assert_response :success
    assert_equal 3, @first.reload.package_count
    assert_not_equal run_revision, response.parsed_body.fetch("run_revision")

    run.update!(status: :assigned)
    patch daily_planning_update_packages_path(order_id: @first.id), params: {
      order_revision: @first.reload.updated_at.iso8601(6), package_count: 1 }, as: :json
    assert_response :conflict
    assert_equal 3, @first.reload.package_count
  end

  test "package edit requires fresh confirmation of a pending publication" do
    @first.update!(package_count: 2)
    run = @company.delivery_runs.new(name: "Publicación pendiente", scheduled_date: @date,
      driver: users(:driver), status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id ])
    run.update!(status: :assigned)
    publication = @company.route_publications.create!(delivery_run: run, requested_by: users(:one),
      state: "pending", input_key: "confirmación anterior")
    sign_in_as users(:one)

    patch daily_planning_update_packages_path(order_id: @first.id), params: {
      order_revision: @first.reload.updated_at.iso8601(6), package_count: 3 }, as: :json

    assert_response :success
    assert_equal 3, @first.reload.package_count
    assert_equal "failed", publication.reload.state
    assert_match(/confirmá la publicación nuevamente/, publication.error_message)
    assert_not run.reload.published_for_follow_up?
  end

  test "date counters follow cancellation date changes and prepared recurrence" do
    sign_in_as users(:one)
    tomorrow = @date + 1
    later = @date + 2
    order = create_order(scheduled_date: tomorrow)
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json" }
    version = response.headers.fetch("ETag")

    order.update!(scheduled_date: later)
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => version }
    assert_response :success
    assert_equal 1, planning_workspace.dig("dateCounts", "unassigned", later.iso8601)
    version = response.headers.fetch("ETag")

    DeliveryOrderEditor.call(order: order, cancel: true)
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => version }
    assert_response :success
    assert_nil planning_workspace.dig("dateCounts", "unassigned", later.iso8601)
    version = response.headers.fetch("ETag")

    tuesday = (@company.local_date..(@company.local_date + 7)).find { |day| day.cwday == 2 }
    generated = DeliveryOrderGenerator.call(company: @company, date: tuesday)
    assert generated.any?
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => version }
    assert_response :success
    assert_equal 1, planning_workspace.dig("dateCounts", "unassigned", tuesday.iso8601)
    assert_equal 1, planning_workspace.dig("dateCounts", "orders", tuesday.iso8601)
  end

  test "name driver and vehicle edits change their own revisions without invalidating road geometry" do
    run = @company.delivery_runs.new(name: "Borrador", scheduled_date: @date, status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id ])
    run.reload
    geometry = RouteGeometryFingerprint.for(run)
    assignment = run.assignment_version
    vehicle_version = run.vehicle_version

    run.update!(name: "Otro nombre")
    assert_equal geometry, RouteGeometryFingerprint.for(run.reload)
    assert_equal assignment, run.assignment_version
    assert_equal vehicle_version, run.vehicle_version

    run.update!(driver: users(:driver))
    assert_equal geometry, RouteGeometryFingerprint.for(run.reload)
    assert_equal assignment + 1, run.assignment_version
    assert_equal vehicle_version, run.vehicle_version

    vehicle = @company.vehicles.create!(name: "Unidad")
    run.update!(vehicle: vehicle)
    assert_equal geometry, RouteGeometryFingerprint.for(run.reload)
    assert_equal assignment + 1, run.assignment_version
    assert_equal vehicle_version + 1, run.vehicle_version

    run.update!(planning_departure: "10:00")
    assert_not_equal geometry, RouteGeometryFingerprint.for(run.reload)
  end

  test "driver cannot read or assign and another company cannot assign orders" do
    sign_in_as users(:driver)
    get daily_planning_path
    assert_response :forbidden
    get daily_planning_status_path, headers: { "Accept" => "application/json" }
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
    @second.update!(window_start: "10:00", window_end: "11:00")
    run = @company.delivery_runs.new(name: "Borrador", scheduled_date: @date, status: :draft, routing_origin: "open")
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id, @second.id ])
    get daily_planning_path(date: @date)
    assert_response :success
    assert_select ".planning-editor", count: 1
    assert_equal run.id.to_s, workspace_run(run).fetch("id")
    assert_equal daily_planning_calculate_path(run_id: run.id), workspace_run(run).fetch("calculateUrl")
    assert_equal daily_planning_optimize_path(run_id: run.id), workspace_run(run).fetch("optimizeUrl")
    assert_equal daily_planning_publish_path(run_id: run.id), workspace_run(run).fetch("publishUrl")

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

    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json" }
    assert_response :success
    assert_equal run.id.to_s, workspace_run(run).fetch("id")
    assert_equal run.updated_at.iso8601(6), workspace_run(run).fetch("revision")
    assert_equal "queued", workspace_run(run).dig("calculation", "state")
    assert_nil workspace_run(run).dig("calculation", "result")
    version = response.headers.fetch("ETag")
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => version }
    assert_response :not_modified
    run.manual_route_calculation.update!(state: "failed", error_message: "OSRM sin conexión")
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => version }
    assert_response :success
    assert_equal "failed", workspace_run(run).dig("calculation", "state")
    assert_equal "OSRM sin conexión", workspace_run(run).dig("calculation", "error")
    assert_no_match(/\d+\.\d+ km/, response.body)
    changed_version = response.headers.fetch("ETag")
    @company.update!(routing_workday_minutes: 420)
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => changed_version }
    assert_response :success
    customer_version = response.headers.fetch("ETag")
    @first.customer.update!(name: "Cliente renombrado")
    get daily_planning_status_path(date: @date), headers: { "Accept" => "application/json", "If-None-Match" => customer_version }
    assert_response :success

    post daily_planning_publish_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6) }
    assert run.reload.draft?
    post daily_planning_publish_path(run_id: run.id), params: { run_revision: run.updated_at.iso8601(6), review_key: RoutePublication.review_key(run) }
    assert_redirected_to daily_planning_path(date: @date, run_id: run.id)
    assert run.reload.assigned?
    assert_equal "manual", run.route_publication.state
  end

  test "manual publication rejects a changed customer with the reviewed key" do
    sign_in_as users(:one)
    run = @company.delivery_runs.new(name: "Revisión", scheduled_date: @date, driver: users(:driver), status: :draft)
    DeliveryRunPlanner.call(company: @company, delivery_run: run, order_ids: [ @first.id, @second.id ])
    revision = run.reload.updated_at.iso8601(6)
    key = RoutePublication.review_key(run)
    @first.customer.update!(address: "Dirección corregida")
    post daily_planning_publish_path(run_id: run.id), params: { run_revision: revision, review_key: key }, as: :json
    assert_response :conflict
    assert run.reload.draft?
    assert_nil run.route_publication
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
    assert_equal load_plan_delivery_run_path(run), workspace_run(run).fetch("loadUrl")
    get load_plan_delivery_run_path(run)
    assert_response :success
    assert_select "td", text: "20"
    get load_plan_delivery_run_path(run, format: :csv)
    assert_response :success
    assert_includes response.body, "Pan,pack,20.0,2"
  end

  private

  def create_order(scheduled_date: @date)
    @company.delivery_orders.create!(customer: customers(:one), scheduled_date: scheduled_date,
      window_start: "08:00", window_end: "09:00",
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 10 } ])
  end
end
