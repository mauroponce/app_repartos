require "test_helper"

class RouteLoadControlTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Carga")
    @company = Company.create!(name: "Agua carga", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 5000, water_price_12l: 3000, load_control_mode: "strict", driver_spontaneous_sales_enabled: true)
    @admin = @company.users.create!(name: "Admin", email_address: "load-admin@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Repartidor", email_address: "load-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published", vehicle: nil)
    @water = @company.products.find_by!(historical_key: "water_20l")
    @type = @water.returnable_container_type
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 2, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
  end

  test "carga sugerida y efectiva funcionan sin vehículo; entrega parcial y envases se calculan desde la visita" do
    load = Water::RouteLoad.new(@route)
    assert_equal 2, load.suggested.fetch(@water.id)
    assert_equal 0, product_row[:loaded]
    record("initial", 3)
    assert_equal 3, product_row[:available]

    result = close(@stop, status: "partially_delivered", quantity: 1, returned: 1,
      rescheduled_to_date: (Date.current + 1).iso8601, pending: 1)
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 1, product_row[:delivered]
    assert_equal 2, product_row[:available]
    assert_equal 1, Water::RouteLoad.new(@route).summary[:containers].find { |row| row[:id] == @type.id }[:recovered]
    assert_equal 1, @company.stops.where(scheduled_date: Date.current + 1).count
  end

  test "visita sin compra no descuenta carga y reposición offline se aplica una sola vez" do
    record("initial", 1)
    result = close(@stop, status: "no_purchase", quantity: 0)
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 1, product_row[:available]
    id = SecureRandom.uuid
    payload = { delivery_route_id: @route.id, origin: "Depósito", items: [ { product_id: @water.id, quantity: 2 } ] }
    assert_equal "applied", process("replenish_load", payload, id: id).operation.status
    assert process("replenish_load", payload, id: id).idempotent_replay
    assert_equal 1, @route.route_load_movements.where(kind: "replenishment").count
    assert_equal 3, product_row[:available]
  end

  test "modo estricto rechaza venta superior y modo informativo registra la diferencia" do
    result = close(@stop, status: "delivered", quantity: 1)
    assert_equal "rejected", result.operation.status
    assert_match(/supera la carga/, result.operation.error_message)
    assert_equal "pending", @stop.reload.status
    @company.update!(load_control_mode: "informative")
    applied = close(@stop, status: "delivered", quantity: 1)
    assert_equal "applied", applied.operation.status, applied.operation.error_message
    assert_equal @water.id, applied.operation.load_warnings.first.fetch("product_id")
    assert_equal(-1, product_row[:available])
  end

  test "venta espontánea consume carga y modo sin control conserva el flujo" do
    record("initial", 2)
    another = @company.customers.create!(name: "Otro", street: "Paz", locality: @customer.locality,
      water_account_opening_known: true)
    payload = { customer_id: another.id, scheduled_date: Date.current.iso8601, delivery_route_id: @route.id,
      products: [ { product_id: @water.id, quantity: 1, unit_price: "5000" } ],
      container_returns: [], payments: {} }
    result = process("create_sale", payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 1, product_row[:available]
    @company.update!(load_control_mode: "off")
    assert_equal "applied", close(@stop, status: "delivered", quantity: 2).operation.status
  end

  test "reposición offline permite venta estricta al sincronizar la jornada siguiente" do
    date = Date.current - 1.day
    @route.update!(scheduled_date: date)
    @stop.update!(scheduled_date: date)
    customer = @company.customers.create!(name: "Cliente nuevo", street: "Paz", locality: @customer.locality,
      water_account_opening_known: true)
    recorded_at = date.in_time_zone(@company.time_zone).change(hour: 16).iso8601
    replenishment = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "replenish_load", client_recorded_at: recorded_at,
      payload: { delivery_route_id: @route.id, origin: "Depósito",
        items: [ { product_id: @water.id, quantity: 2 } ] }
    }).call.operation
    assert_equal "applied", replenishment.status, replenishment.error_message
    sale = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_sale", client_recorded_at: recorded_at,
      payload: { customer_id: customer.id, scheduled_date: date.iso8601, delivery_route_id: @route.id,
        products: [ { product_id: @water.id, quantity: 1, unit_price: "5000" } ],
        payments: {}, container_returns: [] }
    }).call.operation
    assert_equal "applied", sale.status, sale.error_message
    assert_equal 1, product_row[:available]
    assert_equal date, sale.stop.scheduled_date
  end

  test "venta offline registrada antes del retiro conserva el producto y un pedido nuevo lo rechaza" do
    @company.update!(load_control_mode: "off")
    product = @company.products.create!(name: "Soda", price: 200)
    customer = @company.customers.create!(name: "Otro", street: "Paz", locality: @customer.locality,
      water_account_opening_known: true)
    recorded_at = Time.current - 1.minute
    product.update!(active: false, retired_at: Time.current)
    payload = { customer_id: customer.id, scheduled_date: Date.current.iso8601, delivery_route_id: @route.id,
      products: [ { product_id: product.id, quantity: 1, unit_price: "200" } ],
      container_returns: [], payments: {} }
    result = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_sale", client_recorded_at: recorded_at.iso8601,
      payload: payload }).call.operation
    assert_equal "applied", result.status, result.error_message
    assert_equal 200, result.stop.stop_product_lines.find_by!(product: product).unit_price
    fresh_customer = @company.customers.create!(name: "Tercero", street: "Paz", locality: @customer.locality,
      water_account_opening_known: true)
    rejected = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_sale", client_recorded_at: Time.current.iso8601,
      payload: payload.merge(customer_id: fresh_customer.id) }).call.operation
    assert_equal "rejected", rejected.status
  end

  test "administración registra mermas y rindes físicos sin alterar ventas" do
    login(@admin)
    post record_load_admin_delivery_route_path(@route), params: { kind: "initial", origin: "Depósito",
      items: { "0" => { product_id: @water.id, quantity: 3 } } }
    assert_response :redirect
    post record_load_admin_delivery_route_path(@route), params: { kind: "breakage", origin: "Ruta", reason: "Bidón roto",
      items: { "0" => { product_id: @water.id, quantity: 1 } } }
    assert_response :redirect
    assert_equal 2, product_row[:available]
    @stop.update!(status: "no_purchase", completed_at: Time.current, closed_by: @driver)
    @route.update!(status: "completed")
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: 0,
      product_counts: { @water.id.to_s => 1 } }
    assert_nil @route.reload.route_reconciliation
    post confirm_reconciliation_admin_delivery_route_path(@route), params: { counted_cash: 0,
      product_counts: { @water.id.to_s => 1 }, load_reason: "Un bidón no regresó" }
    recon = @route.reload.route_reconciliation
    assert_equal(-1, recon.load_snapshot.fetch("differences").first.fetch("difference"))
    assert_equal 0, @stop.reload.water_delivered_20l
    @water.update!(name: "Bidón 20 L renovado")
    assert_not recon.needs_review?
    get reconciliation_admin_delivery_route_path(@route)
    assert_response :success
    assert_includes response.body, "Un bidón no regresó"
  end

  test "reposición valida repartidor y empresa de la ruta" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 5000, water_price_12l: 3000, load_control_mode: "strict")
    other_driver = other.users.create!(name: "Otro", email_address: "load-other@test.com", password: "password123", role: "driver")
    payload = { delivery_route_id: @route.id, origin: "Depósito", items: [ { product_id: @water.id, quantity: 2 } ] }
    result = DriverSync::ProcessOperation.new(user: other_driver, params: { operation_id: SecureRandom.uuid,
      action: "replenish_load", payload: payload }).call
    assert_equal "rejected", result.operation.status
    assert_equal 0, @route.route_load_movements.count
    assert_raises(Water::RecordRouteLoad::InvalidLoad) do
      Water::RecordRouteLoad.new(route: @route, actor: @driver, kind: "initial", items: payload[:items], origin: "Depósito").call
    end
  end

  test "devolución de producto, pérdida y ajuste autorizado conservan movimientos separados" do
    record("initial", 2)
    returned = process("replenish_load", { delivery_route_id: @route.id, kind: "customer_return", origin: "Cliente",
      items: [ { product_id: @water.id, quantity: 1 } ] })
    assert_equal "applied", returned.operation.status, returned.operation.error_message
    lost = process("replenish_load", { delivery_route_id: @route.id, kind: "loss", origin: "Ruta",
      reason: "Bidón extraviado", items: [ { product_id: @water.id, quantity: 1 } ] })
    assert_equal "applied", lost.operation.status, lost.operation.error_message
    assert_equal 1, product_row[:recovered_products]
    assert_equal 1, product_row[:lost]
    assert_equal 2, product_row[:available]
    rejected = process("replenish_load", { delivery_route_id: @route.id, kind: "adjustment_in", origin: "Ruta",
      reason: "Intento", items: [ { product_id: @water.id, quantity: 3 } ] })
    assert_equal "rejected", rejected.operation.status
    Water::RecordRouteLoad.new(route: @route, actor: @admin, kind: "adjustment_in", origin: "Recuento",
      reason: "Ajuste autorizado", items: [ { product_id: @water.id, quantity: 1 } ]).call
    assert_equal 1, product_row[:adjusted]
    assert_equal 3, product_row[:available]
  end

  test "envases vacíos cargados y devueltos se rinden aparte de los productos" do
    Water::RecordRouteLoad.new(route: @route, actor: @admin, kind: "container_load", origin: "Depósito",
      items: [ { returnable_container_type_id: @type.id, quantity: 3 } ]).call
    Water::RecordRouteLoad.new(route: @route, actor: @admin, kind: "container_return", origin: "Depósito",
      items: [ { returnable_container_type_id: @type.id, quantity: 1 } ]).call
    container = Water::RouteLoad.new(@route).summary[:containers].find { |row| row[:id] == @type.id }
    assert_equal 3, container[:loaded]
    assert_equal 0, container[:recovered]
    assert_equal 1, container[:returned]
    assert_equal 2, container[:expected]
    assert_equal 0, product_row[:delivered]
  end

  private

  def product_row
    Water::RouteLoad.new(@route).summary[:products].find { |row| row[:id] == @water.id }
  end

  def record(kind, quantity)
    Water::RecordRouteLoad.new(route: @route, actor: @admin, kind: kind,
      items: [ { product_id: @water.id, quantity: quantity } ], origin: "Depósito").call
  end

  def process(action, payload, id: SecureRandom.uuid)
    DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: id, action: action, payload: payload }).call
  end

  def close(stop, status:, quantity:, returned: 0, pending: 0, rescheduled_to_date: nil)
    process("close_stop", { stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version,
      status: status, water_delivered_20l: quantity, water_delivered_12l: 0,
      water_returned_20l: returned, water_returned_12l: 0,
      water_pending_20l: pending, water_pending_12l: 0,
      rescheduled_to_date: rescheduled_to_date, payments: {} })
  end

  def login(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
