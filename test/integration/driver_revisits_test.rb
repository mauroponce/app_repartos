require "test_helper"

class DriverRevisitsTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Repasos")
    @company = Company.create!(name: "Agua repasos", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    @driver = @company.users.create!(name: "Chofer", email_address: "revisits-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "in_progress")
    @first = @company.stops.create!(customer: @customer, delivery_route: @route, scheduled_date: Date.current,
      position: 1, water_planned_20l: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    @last = @company.stops.create!(customer: @customer, delivery_route: @route, scheduled_date: Date.current,
      position: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
  end

  test "pospone la misma visita varias veces sin generar operaciones económicas" do
    id = SecureRandom.uuid
    first = process_revisit(@first, id: id, reason: "Cerrado", suggested_time: "15:30")
    assert_equal "applied", first.operation.status
    assert_equal @first.id, first.operation.stop_id
    assert_equal 3, @first.reload.position
    assert @first.pending_revisit?
    assert_equal "Cerrado", @first.postponement_reason
    assert_equal "15:30", @first.postponement_time
    assert process_revisit(@first, id: id).idempotent_replay
    assert_equal 1, @first.reload.postponement_count
    assert_equal "applied", process_revisit(@first, reason: "Volver a llamar").operation.status
    assert_equal 2, @first.reload.postponement_count
    assert_equal 4, @first.position
    assert_equal 2, @company.stops.count
    assert_equal 0, @company.water_payments.count
    assert_equal 0, @company.water_account_entries.count
    assert_equal 0, @company.water_container_movements.count
    assert_equal 0, DeliveryRoute.build_day_totals([ @route.reload ])[:closed_stops]
  end

  test "deshacer repaso restaura el orden solo si la visita sigue igual" do
    source_id = SecureRandom.uuid
    assert_equal "applied", process_revisit(@first, id: source_id).operation.status
    cancel_id = SecureRandom.uuid
    cancel = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: cancel_id, action: "cancel_postponement",
      payload: { stop_id: @first.id, source_operation_id: source_id }
    }).call
    assert_equal "applied", cancel.operation.status, cancel.operation.error_message
    assert_equal 1, @first.reload.position
    assert_nil @first.postponed_at
    assert_equal 0, @first.postponement_count
    assert DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: cancel_id, action: "cancel_postponement",
      payload: { stop_id: @first.id, source_operation_id: source_id }
    }).call.idempotent_replay

    next_id = SecureRandom.uuid
    process_revisit(@first, id: next_id)
    @first.update!(notes: "Cambio de administración")
    stale = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "cancel_postponement",
      payload: { stop_id: @first.id, source_operation_id: next_id }
    }).call
    assert_equal "conflict", stale.operation.status
    assert @first.reload.pending_revisit?
  end

  test "un cierre posterior conserva el historial y limpia el repaso pendiente" do
    version = @first.water_visit_version
    process_revisit(@first)
    assert_equal version, @first.reload.water_visit_version
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @first.id, status: "no_purchase", payload_version: 3,
        water_visit_version: version, product_lines: [], container_returns: [], payments: {} }
    }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "no_purchase", @first.reload.status
    assert_nil @first.postponed_at
    assert_equal 1, @first.postponement_count
    assert_equal 1, DeliveryRoute.build_day_totals([ @route.reload ])[:closed_stops]
    assert_equal "conflict", process_revisit(@first).operation.status
    assert_equal "no_purchase", @first.reload.status
  end

  test "una ruta no finaliza con repasos y la fecha futura no admite postergaciones" do
    process_revisit(@first)
    finish = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "finish_route", payload: { delivery_route_id: @route.id }
    }).call
    assert_equal "rejected", finish.operation.status
    assert_equal "in_progress", @route.reload.status
    @route.update!(scheduled_date: Date.current + 1.day)
    @first.update!(scheduled_date: Date.current + 1.day)
    @last.update!(scheduled_date: Date.current + 1.day)
    assert_equal "rejected", process_revisit(@first).operation.status
    assert_equal 1, @first.reload.postponement_count
  end

  test "reasignación administrativa conserva repaso y rechaza una postergación vieja" do
    source_id = SecureRandom.uuid
    process_revisit(@first, id: source_id, reason: "Reposición")
    other = @company.users.create!(name: "Relevo", email_address: "revisits-replacement@test.com", password: "password123", role: "driver")
    destination = @company.delivery_routes.create!(scheduled_date: Date.current, driver: other, status: "in_progress")
    admin = @company.users.create!(name: "Admin", email_address: "revisits-admin@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    patch assign_admin_stop_path(@first), params: { assign_target: "route:#{destination.id}", from_tracking: "1" }
    assert_response :redirect
    assert_equal destination.id, @first.reload.delivery_route_id
    assert @first.pending_revisit?
    assert_equal "rejected", process_revisit(@first).operation.status
    cancelled = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "cancel_postponement",
      payload: { stop_id: @first.id, source_operation_id: source_id }
    }).call
    assert_equal "conflict", cancelled.operation.status
    assert @first.reload.pending_revisit?
    assert_equal "Reposición", @first.reload.postponement_reason
    get admin_tracking_path(date: Date.current)
    assert_response :see_other
    follow_redirect!
    assert_response :success
    assert_includes response.body, "Volver más tarde"
  end

  test "reparto general conserva dos remitos y sus intentos al repasar" do
    general = Company.create!(name: "General repasos", province_name: "Buenos Aires")
    driver = general.users.create!(name: "General", email_address: "revisits-general@test.com", password: "password123", role: "driver")
    customer = general.customers.create!(name: "Comercio", street: "Paz", locality: @customer.locality)
    route = general.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = general.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current, position: 1)
    %w[R-1 R-2].each do |number|
      general.deliveries.create!(customer: customer, stop: stop, scheduled_date: Date.current,
        remito_number: number, packages_count: 1)
    end
    assert_equal 2, stop.delivery_attempts.count
    result = DriverSync::ProcessOperation.new(user: driver, params: {
      operation_id: SecureRandom.uuid, action: "postpone_stop", payload: { stop_id: stop.id }
    }).call
    assert_equal "applied", result.operation.status
    assert_equal "in_progress", route.reload.status
    assert_equal 2, stop.reload.delivery_attempts.count
    assert_equal 2, stop.deliveries.count
    assert_equal "pending", stop.status
    assert_equal 0, general.incidents.count
    close = DriverSync::ProcessOperation.new(user: driver, params: {
      operation_id: SecureRandom.uuid, action: "close_stop", payload: { stop_id: stop.id, status: "delivered" }
    }).call
    assert_equal "applied", close.operation.status, close.operation.error_message
    assert_equal "delivered", stop.reload.status
    assert_equal 2, stop.delivery_attempts.count
    assert_equal 0, general.customer_schedules.count
  end

  test "no permite posponer una visita de otra empresa" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    customer = other.customers.create!(name: "Ajeno", street: "Paz", locality: @customer.locality)
    route = other.delivery_routes.create!(scheduled_date: Date.current, status: "published")
    stop = other.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current)
    result = process_revisit(stop)
    assert_equal "rejected", result.operation.status
    assert_nil result.operation.stop_id
    assert_equal 0, stop.reload.postponement_count
  end

  private

  def process_revisit(stop, id: SecureRandom.uuid, reason: nil, suggested_time: nil)
    DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: id, action: "postpone_stop",
      payload: { stop_id: stop.id, reason: reason, suggested_time: suggested_time }
    }).call
  end
end
