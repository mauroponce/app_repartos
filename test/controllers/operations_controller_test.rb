require "test_helper"

class OperationsControllerTest < ActionDispatch::IntegrationTest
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
      assert_select ".operations-alerts", text: /1 obligaciones con ventana obligatoria vencida/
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

  test "drivers and foreign tenants cannot manage orders" do
    sign_in_as users(:driver)
    get operations_path
    assert_response :forbidden
    get operations_snapshot_path
    assert_response :forbidden
    get operations_map_data_path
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
    assert payload.dig("runs", 0, "stops", 0, "orders", 0, "revision")
    etag = response.headers.fetch("ETag")
    get operations_map_data_path, headers: { "If-None-Match" => etag }
    assert_response :not_modified
    get operations_map_data_path(date: (@company.local_date + 1).iso8601)
    assert_empty response.parsed_body.fetch("runs")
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
end
