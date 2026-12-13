require "test_helper"
require_relative "../test_helpers/planning_workspace_test_helper"

class OperationsControllerTest < ActionDispatch::IntegrationTest
  include PlanningWorkspaceTestHelper
  include ActionCable::TestHelper

  setup do
    @company = companies(:one)
    @order = @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @company.local_date, window_start: "08:00", window_end: "09:00",
      delivery_order_items_attributes: [ { description: "Pan", unit: "pack", quantity: 10 } ])
    @run = @company.delivery_runs.new(name: "En vivo", scheduled_date: @company.local_date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: @run, order_ids: [ @order.id ])
  end

  test "management sees tenant snapshot and delivery updates broadcast invalidation" do
    sign_in_as users(:one)
    travel_to @company.local_date.in_time_zone(@company.time_zone).change(hour: 12) do
      get operations_path
      assert_response :success
      assert_select "[data-count=pending]", text: "1"
      assert_select ".operations-run", text: /En vivo/
      assert_select "turbo-cable-stream-source", count: 1
      assert_select "head meta[name=turbo-cache-control][content=no-cache]", count: 1
      assert_no_match "Comercio Privado Norte", response.body
      assert_equal "no-store", response.headers["Cache-Control"]
      assert_not_equal "no-referrer", response.headers["Referrer-Policy"]
      assert_broadcasts(Turbo::StreamsChannel.verified_stream_name(Turbo::StreamsChannel.signed_stream_name([ @company, :operations ])), 1) do
        @order.update!(notes: "Aviso")
      end
      DriverVisitRecorder.call(user: users(:driver), visit_id: @order.reload.visit_id, attributes: { status: "closed", notes: "Cerrado" })
      get operations_snapshot_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }
      assert_response :success
      assert_equal "text/vnd.turbo-stream.html", response.media_type
      assert_select "turbo-stream[action=replace][target=operations-board]"
      assert_select "[data-count=failed]", text: "1"
      assert_select "[data-count=pending]", text: "0"
    end
  end

  test "confirmed partial delivery keeps stop progress and shows a closure action" do
    sign_in_as users(:one)
    item = @run.visits.first.delivery_items.first
    DriverVisitRecorder.call(user: users(:driver), visit_id: @order.reload.visit_id,
      attributes: { status: "completed", items: [ { id: item.id, delivered_quantity: 5 } ] })
    get operations_path(date: @company.local_date)
    assert_select ".operations-progress", text: /1 de 1 paradas con resultado/
    assert_select ".operations-attention-link", text: /1 entrega parcial · Revisar faltante/
    assert_select "[data-count=partial]", text: "1"

    get operations_snapshot_path(date: @company.local_date, request_id: 42), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_select "#operations-board[data-snapshot-date='#{@company.local_date.iso8601}'][data-snapshot-request='42']"
  end

  test "drivers and foreign tenants cannot manage orders" do
    sign_in_as users(:driver)
    get operations_path
    assert_response :forbidden
    get operations_snapshot_path
    assert_response :forbidden
    get operations_map_data_path
    assert_response :forbidden
    get operations_order_detail_path(order_id: @order.id)
    assert_response :forbidden
    sign_in_as users(:two)
    post operations_dispatch_path(order_id: @order.id), params: { dispatch: {
      revision: OperationsDispatch.revision(@order.reload), target_run_id: "", date: @company.local_date + 1, reason: "Otro día" } }
    assert_response :not_found
  end

  test "map endpoint serves stops without GPS and scopes date and tenant" do
    sign_in_as users(:one)
    get operations_map_data_path
    assert_response :success
    payload = response.parsed_body
    assert_equal [ @run.id ], payload.fetch("runs").map { |row| row.fetch("id") }
    assert_equal @order.id, payload.dig("runs", 0, "stops", 0, "order_ids", 0)
    assert_empty payload.fetch("locations")
    assert_nil payload.dig("runs", 0, "geometry")
    assert_equal @order.id, payload.dig("runs", 0, "stops", 0, "orders", 0, "id")
    assert_nil payload.dig("runs", 0, "stops", 0, "orders", 0, "items")
    etag = response.headers.fetch("ETag")
    get operations_map_data_path, headers: { "If-None-Match" => etag }
    assert_response :not_modified
    get operations_map_data_path(date: (@company.local_date + 1).iso8601)
    assert_empty response.parsed_body.fetch("runs")
  end

  test "unassigned map data includes a safe contextual summary and preserves orders without coordinates" do
    sign_in_as users(:one)
    located = @company.customers.create!(name: "<img src=x onerror=alert(1)>", address: "Punto 1", city: "Adrogué",
      latitude: -34.8, longitude: -58.35, location_verification: "manual")
    missing = @company.customers.create!(name: "Sin mapa", address: "Punto 2", city: "Adrogué")
    orders = [ located, missing ].map do |customer|
      @company.delivery_orders.create!(customer: customer, scheduled_date: @company.local_date, notes: "Llamar antes",
        window_start: "09:00", window_end: "12:00",
        delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 2 } ])
    end
    get operations_map_data_path(screen: "planning")
    assert_response :success
    rows = response.parsed_body.fetch("unassigned").index_by { |row| row.fetch("id") }
    assert_equal orders.map(&:id).sort, rows.keys.sort
    assert_equal "<img src=x onerror=alert(1)>", rows.dig(orders.first.id, "name")
    assert_nil rows.dig(orders.first.id, "items")
    assert_nil rows.dig(orders.first.id, "notes")
    assert_nil rows.dig(orders.last.id, "latitude")
    assert_equal "ubicacion_pendiente", rows.dig(orders.last.id, "location_status")
    assert_nil rows.dig(orders.first.id, "revision")
    assert_equal @company.local_date.iso8601, response.parsed_body.fetch("current_date")
    get operations_map_data_path
    assert_empty response.parsed_body.fetch("unassigned")
    get operations_order_detail_path(order_id: orders.first.id)
    assert_response :success
    assert_equal "Caja", response.parsed_body.dig("items", 0, "description")
    assert_equal "Llamar antes", response.parsed_body.fetch("notes")
    assert response.parsed_body.fetch("revision")
    sign_in_as users(:two)
    get operations_order_detail_path(order_id: orders.first.id)
    assert_response :not_found
  end

  test "map offers a driverless draft as a destination without publishing it" do
    sign_in_as users(:one)
    draft = @company.delivery_runs.create!(name: "Refuerzo", scheduled_date: @company.local_date, status: :draft)
    get operations_map_data_path
    destination = response.parsed_body.fetch("destinations").find { |row| row.fetch("id") == draft.id }
    assert_equal "draft", destination.fetch("status")
    assert_nil destination.fetch("driver")
    assert_equal @company.local_date.iso8601, destination.fetch("date")
    post operations_dispatch_path(order_id: @order.id), params: { dispatch: {
      revision: OperationsDispatch.revision(@order.reload), target_run_id: draft.id,
      date: @company.local_date, reason: "Preparar refuerzo" } }, as: :json
    assert_response :success
    assert_equal "draft", response.parsed_body.fetch("destination_state")
    assert_equal draft.id, @order.reload.visit.delivery_run_id
    assert_equal "draft", draft.reload.status
  end

  test "a new company sees a short setup guide that disappears when ready" do
    company = Company.create!(name: "Nueva")
    admin = company.users.create!(name: "Administración", email_address: "nueva-#{SecureRandom.hex(4)}@test.local",
      password: "Password-2026", role: :administrator)
    company.update!(primary_administrator: admin)
    sign_in_as admin
    get operations_path
    assert_select ".operations-start-guide", text: /Agregar repartidor/
    company.update!(depot_latitude: -34.8, depot_longitude: -58.35)
    get operations_path
    assert_select ".operations-start-guide", text: /Agregar repartidor/
    company.customers.create!(name: "Cliente", address: "Calle 1", city: "Adrogué")
    get operations_path
    assert_select ".operations-start-guide", text: /Agregar repartidor/
    company.users.create!(name: "Chofer", email_address: "chofer-#{SecureRandom.hex(4)}@test.local",
      password: "Password-2026", role: :driver)
    get operations_path
    assert_select ".operations-start-guide", text: /Prepará tu primera jornada/
    company.delivery_orders.create!(customer: company.customers.first, scheduled_date: company.local_date + 1,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 1 } ])
    company.update!(depot_latitude: nil, depot_longitude: nil)
    get operations_path
    assert_select ".operations-start-guide", text: /Planificar primera ruta/
    assert_select ".operations-start-guide", text: /Configurar depósito/, count: 0
    run = company.delivery_runs.create!(name: "Recorrido abierto", scheduled_date: company.local_date + 1)
    assert run.persisted?
    get operations_path
    assert_select ".operations-start-guide", count: 0
    assert_select "a", text: "Planificar rutas"
  end

  test "vehicle change is audited without invalidating offline visit proof" do
    sign_in_as users(:one)
    vehicle = @company.vehicles.create!(name: "Unidad 2")
    proof_revision = DriverWorkSnapshot.revision(@run.visits.first)
    post operations_change_vehicle_path(run_id: @run.id), params: { vehicle_change: {
      vehicle_id: vehicle.id, vehicle_version: @run.vehicle_version, reason: "Cambio de unidad" } }, as: :json
    assert_response :success
    assert_equal vehicle.id, @run.reload.vehicle_id
    assert_equal 1, @run.vehicle_version
    assert_equal 0, @run.assignment_version
    assert_equal proof_revision, DriverWorkSnapshot.revision(@run.visits.first.reload)
    assert_equal "Cambio de unidad", @company.delivery_run_vehicle_changes.last.reason

    post operations_change_vehicle_path(run_id: @run.id), params: { vehicle_change: {
      vehicle_id: "", vehicle_version: 0, reason: "Otra vez" } }, as: :json
    assert_response :conflict
    assert_equal vehicle.id, @run.reload.vehicle_id
  end

  test "supervisor reprograms from operations and audit is visible" do
    sign_in_as users(:supervisor)
    post operations_dispatch_path(order_id: @order.id), params: { dispatch: {
      revision: OperationsDispatch.revision(@order.reload), target_run_id: "", date: @company.local_date + 1, reason: "Pedido del cliente" } }
    assert_redirected_to operations_path
    follow_redirect!
    assert_select "[data-count=pending]", text: "0"
    assert_match "Pedido del cliente", response.body
    assert_equal @company.local_date + 1, @order.reload.scheduled_date, response.headers["Location"].to_s
  end

  test "closure reprograms selected pending delivery and rejects stale revision" do
    sign_in_as users(:supervisor)
    get operations_path
    assert_select "#operations-close form[action='#{operations_reschedule_closure_path}']"
    revision = OperationsDispatch.revision(@order.reload)
    @order.update!(notes: "Cambio concurrente")
    post operations_reschedule_closure_path, params: { date: @company.local_date, target_date: @company.local_date + 1,
      reason: "Reintentar", orders: { @order.id.to_s => { selected: "1", revision: revision } } }
    assert_equal @company.local_date, @order.reload.scheduled_date
    post operations_reschedule_closure_path, params: { date: @company.local_date, target_date: @company.local_date + 1,
      reason: "Reintentar", orders: { @order.id.to_s => { selected: "1", revision: OperationsDispatch.revision(@order) } } }
    assert_equal @company.local_date + 1, @order.reload.scheduled_date
    assert_equal 1, @company.delivery_dispatch_changes.where(delivery_order_id: @order.id).count
  end

  test "closure selects compatible orders from the selected and earlier dates in one atomic batch" do
    yesterday = @company.delivery_orders.create!(customer: customers(:one), scheduled_date: @company.local_date - 1,
      delivery_order_items_attributes: [ { description: "Ayer", unit: "pack", quantity: 3 } ])
    sign_in_as users(:supervisor)
    get operations_path
    assert_select "#operations-close fieldset", text: /Pendientes de fechas anteriores/ do
      assert_select "input[name='orders[#{yesterday.id}][selected]']"
    end
    assert_match "fecha original #{yesterday.scheduled_date.strftime('%d/%m/%Y')}", response.body
    post operations_reschedule_closure_path, params: { date: @company.local_date, target_date: @company.local_date + 1,
      reason: "Revisado con encargado", orders: {
        @order.id.to_s => { selected: "1", revision: OperationsDispatch.revision(@order.reload) },
        yesterday.id.to_s => { selected: "1", revision: OperationsDispatch.revision(yesterday) }
      } }
    follow_redirect!
    assert_nil flash[:alert], flash[:alert]
    assert_equal @company.local_date + 1, @order.reload.scheduled_date
    assert_equal @company.local_date + 1, yesterday.reload.scheduled_date
    assert_equal 2, @company.delivery_dispatch_changes.where(delivery_order_id: [ @order.id, yesterday.id ]).count
  end

  test "pending and failed publications stay in planning until the driver can receive them" do
    sign_in_as users(:one)
    publication = @company.route_publications.create!(delivery_run: @run, requested_by: users(:one), state: "pending")
    get operations_path
    assert_select ".operations-run", count: 0
    assert_select ".operations-empty-state", text: /Todavía no hay rutas publicadas/
    get operations_map_data_path
    assert_empty response.parsed_body.fetch("runs")
    get operations_map_data_path(screen: "planning")
    assert_equal [ @run.id ], response.parsed_body.fetch("runs").map { |row| row.fetch("id") }
    get daily_planning_path(date: @company.local_date)
    assert_equal "pending", workspace_run(@run).fetch("publication")
    assert_not workspace_run(@run).fetch("published")

    publication.update!(state: "failed", error_message: "OSRM no respondió")
    get daily_planning_path(date: @company.local_date)
    assert_equal "OSRM no respondió", workspace_run(@run).fetch("publicationError")
    assert_equal daily_planning_publish_path(run_id: @run.id), workspace_run(@run).fetch("publishUrl")
    assert workspace_run(@run).fetch("reviewKey").present?
    RoutePublication.use_manual!(user: users(:one), run: @run, review_key: RoutePublication.review_key(@run.reload))
    get operations_path
    assert_select ".operations-run", count: 1
    get daily_planning_path(date: @company.local_date)
    assert workspace_run(@run).fetch("published")
  end

  test "two routes for the same driver remain distinct without GPS" do
    sign_in_as users(:one)
    customer = @company.customers.create!(name: "Otro comercio", address: "Calle 200", city: "Adrogué")
    order = @company.delivery_orders.create!(customer: customer, scheduled_date: @company.local_date,
      delivery_order_items_attributes: [ { description: "Caja", unit: "box", quantity: 2 } ])
    second = @company.delivery_runs.new(name: "Refuerzo sur", scheduled_date: @company.local_date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: second, order_ids: [ order.id ])
    get operations_path
    assert_select ".operations-run", count: 2
    assert_select ".operations-progress", text: /0 de 2 paradas con resultado/
    get operations_map_data_path
    assert_equal [ @run.id, second.id ], response.parsed_body.fetch("runs").map { |row| row.fetch("id") }
    assert_empty response.parsed_body.fetch("locations")
  end

  test "bulk transfer is atomic on a stale order and scoped to the manager company" do
    sign_in_as users(:one)
    customer = @company.customers.create!(name: "Mayorista", address: "Calle 300", city: "Adrogué")
    second_order = @company.delivery_orders.create!(customer: customer, scheduled_date: @company.local_date,
      delivery_order_items_attributes: [ { description: "Bolsa", unit: "box", quantity: 1 } ])
    source = @company.delivery_runs.new(name: "Otro origen", scheduled_date: @company.local_date, driver: users(:driver), status: :assigned)
    DeliveryRunPlanner.call(company: @company, delivery_run: source, order_ids: [ second_order.id ])
    target = @company.delivery_runs.create!(name: "Destino", scheduled_date: @company.local_date, status: :draft)
    rows = { @order.id.to_s => { selected: "1", revision: OperationsDispatch.revision(@order.reload) },
      second_order.id.to_s => { selected: "1", revision: OperationsDispatch.revision(second_order.reload) } }
    second_order.update!(notes: "Cambio simultáneo")
    post operations_bulk_transfer_path, params: { date: @company.local_date, target_run_id: target.id,
      target_revision: target.updated_at.iso8601(6), reason: "Reparto de refuerzo", orders: rows }
    assert_response :unprocessable_entity
    assert_equal 2, css_select('input[form="operations-bulk-transfer-form"][type="checkbox"]').count { |input| input["checked"] }
    assert_equal @run.id, @order.reload.visit.delivery_run_id
    assert_equal source.id, second_order.reload.visit.delivery_run_id

    rows[second_order.id.to_s][:revision] = OperationsDispatch.revision(second_order.reload)
    post operations_bulk_transfer_path, params: { date: @company.local_date, target_run_id: target.id,
      target_revision: target.updated_at.iso8601(6), reason: "Reparto de refuerzo", orders: rows }
    assert response.redirect?, css_select('[role="alert"]').map(&:text).join(" · ")
    assert_redirected_to operations_path(date: @company.local_date, run_id: target.id)
    assert_equal target.id, @order.reload.visit.delivery_run_id
    assert_equal target.id, second_order.reload.visit.delivery_run_id
    assert_equal 2, @company.delivery_dispatch_changes.where(delivery_order_id: [ @order.id, second_order.id ]).count
    sign_in_as users(:two)
    post operations_bulk_transfer_path, params: { date: @company.local_date, target_run_id: target.id,
      target_revision: target.updated_at.iso8601(6), reason: "Ajena", orders: rows }
    assert_response :unprocessable_entity
  end

  test "planning and follow up keep independent dates in one session" do
    sign_in_as users(:one)
    tomorrow = @company.local_date + 1
    later = tomorrow + 1
    get daily_planning_path(date: tomorrow)
    get operations_path
    assert_select "[data-operations-target=date][value='#{@company.local_date.iso8601}']"
    get operations_path(date: later)
    get daily_planning_path
    assert_select "[data-daily-planning-target=date][value='#{tomorrow.iso8601}']"
    get operations_path
    assert_select "[data-operations-target=date][value='#{later.iso8601}']"
  end

  test "a day without activity shows a useful empty state without zero alerts" do
    sign_in_as users(:one)
    date = @company.local_date + 10
    get operations_path(date: date)
    assert_select ".operations-empty-state", text: /Todavía no hay rutas publicadas/
    assert_select ".operations-alerts", count: 0
    assert_select ".operations-incident-link", count: 0
    assert_select "a[href='#{daily_planning_path(date: date)}']"
  end
end
