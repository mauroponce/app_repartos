require "test_helper"

class DriverBulkVisitsTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Visitas")
    @company = Company.create!(name: "Agua visitas", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, driver_visit_only: true)
    @driver = @company.users.create!(name: "Repartidor", email_address: "bulk-driver@test.com", password: "password123", role: "driver")
    customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @first = @company.stops.create!(customer: customer, delivery_route: @route, scheduled_date: Date.current,
      position: 1, water_planned_20l: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    @last = @company.stops.create!(customer: customer, delivery_route: @route, scheduled_date: Date.current,
      position: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
  end

  test "confirmar visitas seleccionadas registra solo el hecho de la visita" do
    id = SecureRandom.uuid
    first = confirm(@first, id: id)
    assert_equal "applied", first.operation.status, first.operation.error_message
    assert_equal "visited", @first.reload.status
    assert_equal "in_progress", @route.reload.status
    assert_equal 0, @first.water_delivered_20l
    assert_equal 0, @company.water_payments.count
    assert_equal 0, @company.water_account_entries.count
    assert_equal 0, @company.water_container_movements.count
    assert confirm(@first, id: id).idempotent_replay
    assert_equal "conflict", confirm(@first).operation.status
    assert_equal "applied", confirm(@last).operation.status
    assert_equal "completed", @route.reload.status
  end

  test "ochenta visitas se confirman sin inventar ventas ni cobros" do
    78.times do |index|
      @company.stops.create!(customer: @first.customer, delivery_route: @route,
        scheduled_date: Date.current, position: index + 3)
    end

    @route.stops.order(:position).each do |stop|
      assert_equal "applied", confirm(stop).operation.status
    end

    assert_equal 80, @route.stops.where(status: "visited").count
    assert_equal "completed", @route.reload.status
    assert_equal 0, @company.water_payments.count
    assert_equal 0, @company.water_account_entries.count
  end

  test "administración reabre una visita realizada con motivo y auditoría" do
    confirm(@first)
    confirm(@last)
    assert_equal "completed", @route.reload.status
    admin = @company.users.create!(name: "Administradora", email_address: "bulk-admin@test.com",
      password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    get correction_admin_stop_path(@first)
    assert_response :success
    assert_includes response.body, "Reabrir visita"
    stale_version = @first.reload.updated_at.iso8601(6)
    @first.update!(notes: "Cambió la indicación")
    patch correct_admin_stop_path(@first), params: { status: "pending",
      visit_version: stale_version, reason: "Cierre cargado por error" }
    assert_equal "visited", @first.reload.status
    patch correct_admin_stop_path(@first), params: { status: "pending",
      visit_version: @first.reload.updated_at.iso8601(6), reason: "Cierre cargado por error" }
    assert_response :redirect
    assert_equal "pending", @first.reload.status
    assert_equal "in_progress", @route.reload.status
    assert @route.delivery_route_events.exists?(kind: "stop_corrected")
  end

  test "un repaso o cambio de versión impide confirmar la visita" do
    @first.update!(notes: "Cambio de administración")
    stale = confirm(@first, version: "versión anterior")
    assert_equal "conflict", stale.operation.status
    assert_equal "pending", @first.reload.status
    @first.update!(postponed_at: Time.current)
    revisit = confirm(@first)
    assert_equal "conflict", revisit.operation.status
    assert_equal "pending", @first.reload.status
  end

  test "un repaso se confirma solo con declaración explícita" do
    @first.update!(postponed_at: Time.current)
    assert_equal "conflict", confirm(@first).operation.status
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "confirm_visit",
      payload: { stop_id: @first.id, visit_version: @first.updated_at.iso8601(6), revisit_confirmed: true }
    }).call
    assert_equal "applied", result.operation.status
    assert_equal "visited", @first.reload.status
    assert_nil @first.postponed_at
  end

  test "modo solo recorridos rechaza operaciones comerciales de una hoja vieja" do
    @company.update!(driver_visit_only: true)
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @first.id, status: "delivered" }
    }).call
    assert_equal "rejected", result.operation.status
    assert_equal "pending", @first.reload.status
    paid = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @first.id, status: "not_delivered", payments: { cash: "100" } }
    }).call
    assert_equal "rejected", paid.operation.status
    assert_equal "applied", confirm(@first).operation.status
  end

  test "empresa con control comercial no admite confirmación conjunta sin resultado comercial" do
    @company.update!(driver_visit_only: false)
    result = confirm(@first)
    assert_equal "rejected", result.operation.status
    assert_equal "pending", @first.reload.status
  end

  test "la hoja declara el modo solo recorridos sin carga ni caja" do
    @company.update!(driver_visit_only: true, load_control_mode: "informative")
    assert_equal "informative", @company.reload.load_control_mode
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path, as: :json
    assert_response :success
    assert_equal true, response.parsed_body.fetch("visit_only")
    assert_equal "off", response.parsed_body.fetch("load_control_mode")
    assert_nil response.parsed_body.fetch("routes").first.fetch("cash_to_render")
  end

  test "volver a control comercial conserva las preferencias configuradas" do
    @company.update!(driver_orders_enabled: true, driver_customer_creation_enabled: true,
      driver_customer_recurrence_enabled: true, load_control_mode: "informative")
    @company.reload.update!(driver_visit_only: false)
    assert @company.reload.driver_orders_enabled?
    assert @company.driver_customer_creation_enabled?
    assert @company.driver_customer_recurrence_enabled?
    assert_equal "informative", @company.load_control_mode
  end

  test "la corrección reabre solo una declaración vigente y sin rendición" do
    assert_equal "applied", confirm(@first).operation.status
    old_version = @first.reload.updated_at.iso8601(6)
    correction = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @first.id, visit_version: old_version }
    }).call
    assert_equal "applied", correction.operation.status, correction.operation.error_message
    assert_equal "pending", @first.reload.status
    assert_nil @first.completed_at
    assert_equal "rejected", DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @first.id, visit_version: old_version }
    }).call.operation.status
  end

  test "deshacer offline usa la versión confirmada de su operación original" do
    id = SecureRandom.uuid
    applied = confirm(@first, id: id)
    assert_equal "applied", applied.operation.status
    assert_equal @first.reload.updated_at.iso8601(6), applied.operation.payload.fetch("result_visit_version")
    correction = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @first.id, source_operation_id: id }
    }).call
    assert_equal "applied", correction.operation.status
    assert_equal "pending", @first.reload.status

    second_id = SecureRandom.uuid
    confirm(@first, id: second_id)
    @first.update!(notes: "Cambio de administración")
    stale = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "reopen_visit",
      payload: { stop_id: @first.id, source_operation_id: second_id }
    }).call
    assert_equal "conflict", stale.operation.status
    assert_equal "visited", @first.reload.status
  end

  private

  def confirm(stop, id: SecureRandom.uuid, version: stop.updated_at.iso8601(6))
    DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: id, action: "confirm_visit", payload: { stop_id: stop.id, visit_version: version }
    }).call
  end
end
