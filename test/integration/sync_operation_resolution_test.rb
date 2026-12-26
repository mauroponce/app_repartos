require "test_helper"

class SyncOperationResolutionTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Conciliación integral")
    @company = Company.create!(name: "Agua conciliación", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600, driver_orders_enabled: true)
    @admin = @company.users.create!(name: "Admin", email_address: "integral-admin@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Chofer", email_address: "integral-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @product = @company.products.find_by!(historical_key: "water_20l")
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
  end

  test "reintento corregido conserva el pedido rechazado y su fecha de registro" do
    date = Date.current - 1.day
    payload = { customer_id: @customer.id, scheduled_date: date.iso8601,
      products: [ { product_id: @product.id, quantity: 2, unit_price: "999" } ] }
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_order", payload: payload,
      client_recorded_at: date.in_time_zone(@company.time_zone).change(hour: 15).iso8601
    }).call.operation
    assert_equal "rejected", rejected.status
    get admin_sync_operation_path(rejected)
    assert_response :success
    assert_select "body", text: /Corregir y reintentar/
    payload[:products][0][:unit_price] = "1000"
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "retry", corrected_payload: payload.to_json,
      resolution_reason: "Precio verificado con el cliente"
    }
    assert_response :redirect
    assert_equal "retry", rejected.reload.resolution_decision
    assert_equal "rejected", rejected.status
    assert_equal "applied", rejected.confirmed_operation.status
    assert_equal date, rejected.confirmed_operation.stop.scheduled_date
    assert_equal 1, @company.stops.count
  end

  test "descarte de repaso rechazado deja intacta la visita pendiente" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: Date.current)
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "postpone_stop", payload: { stop_id: stop.id, suggested_time: "99:99" }
    }).call.operation
    assert_equal "rejected", rejected.status
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "discard", resolution_reason: "Horario inválido; visita sigue asignada"
    }
    assert_equal "discard", rejected.reload.resolution_decision
    assert_equal "pending", stop.reload.status
    assert_equal 0, stop.postponement_count
  end

  test "alta duplicada se vincula con cliente existente para liberar sus operaciones dependientes" do
    @company.update!(driver_customer_creation_enabled: true)
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_customer",
      payload: { name: @customer.name, street: @customer.street, locality_id: @customer.locality_id }
    }).call.operation
    assert_equal "rejected", rejected.status
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "link_customer", customer_id: @customer.id,
      resolution_reason: "Domicilio y titular verificados"
    }
    assert_equal @customer, rejected.reload.customer
    assert_equal "link_customer", rejected.resolution_decision
    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get resolutions_driver_sync_operations_path, params: { operation_ids: [ rejected.operation_id ] }, as: :json
    assert_response :success
    assert_equal @customer.id, response.parsed_body.fetch("details").first.fetch("customer_id")
  end
end
