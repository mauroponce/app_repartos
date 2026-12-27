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
      resolution_decision: "retry", corrections: { products: { "0" => { unit_price: "1000" } } },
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

  test "repartos muestra rechazos sin ruta de jornadas previas y oculta los resueltos" do
    old = @company.sync_operations.create!(user: @driver, operation_id: SecureRandom.uuid,
      action: "create_customer", status: "rejected", payload: { name: "Anterior", street: "Mitre" },
      error_message: "Revisar alta", processed_at: 2.days.ago)
    get admin_planning_path
    assert_includes response.body, "Revisar alta"
    get admin_sync_operations_path(date: 2.days.ago.to_date)
    assert_response :success
    assert_includes response.body, "Revisar alta"
    patch resolve_admin_sync_operation_path(old), params: {
      resolution_decision: "discard", resolution_reason: "Alta descartada por el cliente" }
    get admin_planning_path
    assert_not_includes response.body, "Revisar alta"
    get admin_sync_operations_path
    assert_not_includes response.body, "Revisar alta"
  end

  test "un alta vinculada permite sincronizar pedido y recurrencia dependientes" do
    @company.update!(driver_customer_creation_enabled: true, driver_customer_recurrence_enabled: true)
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_customer",
      payload: { name: @customer.name, street: @customer.street, locality_id: @customer.locality_id }
    }).call.operation
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "link_customer", customer_id: @customer.id,
      resolution_reason: "Mismo cliente verificado" }
    assert_equal "link_customer", rejected.reload.resolution_decision
    order = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_order",
      payload: { customer_creation_operation_id: rejected.operation_id,
        scheduled_date: Date.current.iso8601, products: [ { product_id: @product.id, quantity: 1, unit_price: "1000" } ] }
    }).call.operation
    assert_equal "applied", order.status, order.error_message
    assert_equal @customer.id, order.stop.customer_id
    schedule = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_schedule",
      payload: { customer_creation_operation_id: rejected.operation_id, weekday: Date.current.cwday,
        interval_weeks: 1, starts_on: Date.current.iso8601 }
    }).call.operation
    assert_equal "applied", schedule.status, schedule.error_message
    assert_equal @customer.id, schedule.customer_id
  end

  test "no vincula una operación de otro cliente aunque falten asociaciones persistidas" do
    other = @company.customers.create!(name: "Otro", street: "Paz", locality: @customer.locality)
    payload = { "customer_id" => @customer.id, "scheduled_date" => Date.current.iso8601 }
    rejected = @company.sync_operations.create!(user: @driver, action: "create_order", status: "rejected",
      operation_id: SecureRandom.uuid, payload: payload)
    applied = @company.sync_operations.create!(user: @driver, action: "create_order", status: "applied",
      operation_id: SecureRandom.uuid, customer: other, payload: payload)
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "link", confirmed_operation_id: applied.id, resolution_reason: "Parece igual" }
    assert_nil rejected.reload.resolved_at
    assert_redirected_to admin_sync_operation_path(rejected)
  end

  test "alta corregida habilita una venta dependiente sin crear rechazos sucesivos" do
    @company.update!(driver_customer_creation_enabled: true, driver_spontaneous_sales_enabled: true)
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_customer",
      payload: { name: @customer.name, street: @customer.street, locality_id: @customer.locality_id }
    }).call.operation
    assert_equal "rejected", rejected.status
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "retry", corrections: { name: "Cliente distinto", duplicate_confirmed: "1" },
      resolution_reason: "Se confirmó que es otra persona" }
    created = rejected.reload.customer
    assert created
    assert_equal "retry", rejected.resolution_decision
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    sale = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_sale",
      payload: { customer_creation_operation_id: rejected.operation_id, delivery_route_id: route.id,
        scheduled_date: Date.current.iso8601, products: [ { product_id: @product.id, quantity: 1, unit_price: "1000" } ],
        payments: {}, container_returns: [] }
    }).call.operation
    assert_equal "applied", sale.status, sale.error_message
    assert_equal created.id, sale.stop.customer_id
  end

  test "cierre rechazado sin otro cierre se puede descartar con motivo" do
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    stop = @company.stops.create!(customer: @customer, delivery_route: route, scheduled_date: Date.current)
    rejected = @company.sync_operations.create!(user: @driver, action: "close_stop", status: "rejected",
      operation_id: SecureRandom.uuid, stop: stop, delivery_route: route,
      payload: { stop_id: stop.id, status: "invalid" }, error_message: "Resultado inválido")
    get admin_sync_operation_path(rejected)
    assert_response :success
    assert_select "button", text: "Corregir y reintentar"
    assert_select "button", text: "Descartar con motivo"
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "discard", resolution_reason: "No hubo entrega; visita pendiente" }
    assert_equal "discard", rejected.reload.resolution_decision
    assert_equal "pending", stop.reload.status
  end

  test "movimiento de carga rechazado se corrige por cantidad" do
    @company.update!(load_control_mode: "strict")
    route = @company.delivery_routes.create!(driver: @driver, scheduled_date: Date.current, status: "published")
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "replenish_load",
      payload: { delivery_route_id: route.id, origin: "Depósito",
        items: [ { product_id: @product.id, quantity: 0 } ] }
    }).call.operation
    assert_equal "rejected", rejected.status
    get admin_sync_operation_path(rejected)
    assert_response :success
    assert_select "input[name='corrections[items][0][quantity]']"
    patch resolve_admin_sync_operation_path(rejected), params: {
      resolution_decision: "retry", corrections: { items: { "0" => { quantity: "2" } } },
      resolution_reason: "Carga física comprobada" }
    assert_equal "retry", rejected.reload.resolution_decision
    assert_equal 2, route.route_load_movements.find_by!(sync_operation: rejected.confirmed_operation).quantity
  end
end
