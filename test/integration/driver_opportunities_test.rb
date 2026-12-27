require "test_helper"

class DriverOpportunitiesTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Oportunidades")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 5000, water_price_12l: 3000,
      driver_orders_enabled: true, driver_spontaneous_sales_enabled: true)
    @driver = @company.users.create!(name: "Repartidor", email_address: "opportunities-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente nuevo", street: "Belgrano", phone: "1155550000",
      locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @product = @company.products.create!(name: "Pack", price: 2500, sale_unit: "pack")
    @customer.customer_products.create!(company: @company, product: @product, special_price: 2000)
  end

  test "pedido futuro conserva precios y queda sin ruta para planificación" do
    date = Date.current + 2.days
    id = SecureRandom.uuid
    result = process("create_order", order_payload(date), id: id)
    assert_equal "applied", result.operation.status, result.operation.error_message
    stop = result.operation.stop
    assert_nil stop.delivery_route
    assert_equal date, stop.scheduled_date
    assert_equal 2, stop.stop_product_lines.find_by!(product: @product).planned_quantity
    assert_equal 2000, stop.stop_product_lines.find_by!(product: @product).unit_price
    assert process("create_order", order_payload(date), id: id).idempotent_replay
    assert_equal 1, @company.stops.where(customer: @customer, scheduled_date: date).count
    assert_nil stop.customer_schedule_id
    admin = @company.users.create!(name: "Admin", email_address: "opportunities-admin@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: admin.email_address, password: "password123" }
    get admin_planning_path(date: date)
    assert_response :success
    assert_includes response.body, "Cliente nuevo"
  end

  test "venta espontánea usa rendición, cuenta corriente y cobro mixto" do
    payload = order_payload(Date.current).merge(delivery_route_id: @route.id,
      payments: { cash: "1000", transfer: "500" }, container_returns: [])
    result = process("create_sale", payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    stop = result.operation.stop.reload
    assert_equal "delivered", stop.status
    assert_equal @route.id, stop.delivery_route_id
    assert_equal 4000, stop.water_delivered_value
    assert_equal 3000, @customer.water_account_balance
    assert_equal 1, stop.water_payments.where(method: "cash", status: "confirmed").count
    assert_equal 1, stop.water_payments.where(method: "transfer", status: "pending").count
    assert_equal 4000, DeliveryRoute.build_day_totals([ @route.reload ])[:water_sales]
    assert_equal 1000, DeliveryRoute.build_day_totals([ @route.reload ])[:water_cash]
    assert_equal 500, DeliveryRoute.build_day_totals([ @route.reload ])[:water_transfer_pending]
  end

  test "venta offline de ayer se aplica a su jornada y no altera una rendición confirmada" do
    yesterday = Date.current - 1.day
    route = @company.delivery_routes.create!(scheduled_date: yesterday, driver: @driver, status: "completed")
    payload = order_payload(yesterday).merge(delivery_route_id: route.id, payments: {}, container_returns: [])
    recorded_at = yesterday.in_time_zone(@company.time_zone).change(hour: 16)
    first = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_sale", payload: payload,
      client_recorded_at: recorded_at.iso8601
    }).call.operation
    assert_equal "applied", first.status, first.error_message
    assert_equal yesterday, first.stop.scheduled_date
    route.update!(status: "completed", completed_at: Time.current)
    @company.route_reconciliations.create!(delivery_route: route, confirmed_by: @driver,
      confirmed_at: Time.current, expected_cash: 0, counted_cash: 0, collected_total: 0, difference: 0)
    second = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_sale", payload: payload,
      client_recorded_at: recorded_at.iso8601
    }).call.operation
    assert_equal "rejected", second.status
    assert_match(/rendida/, second.error_message)
    assert_equal 1, @company.stops.where(delivery_route: route).count
  end

  test "visita pendiente impide duplicar y visita realizada permite otra venta" do
    existing = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    first = process("create_sale", order_payload(Date.current).merge(delivery_route_id: @route.id, payments: {}))
    assert_equal "rejected", first.operation.status
    assert_match(/visita pendiente/, first.operation.error_message)
    assert_equal 1, @company.stops.where(customer: @customer, scheduled_date: Date.current).count
    existing.update!(status: "no_purchase", completed_at: Time.current, closed_by: @driver)
    second = process("create_sale", order_payload(Date.current).merge(delivery_route_id: @route.id, payments: {}))
    assert_equal "applied", second.operation.status, second.operation.error_message
    assert_equal "no_purchase", existing.reload.status
    assert_equal 2, @company.stops.where(customer: @customer, scheduled_date: Date.current).count
  end

  test "permisos y precios se validan en servidor" do
    @company.update!(driver_orders_enabled: false)
    assert_equal "rejected", process("create_order", order_payload(Date.current + 1.day)).operation.status
    @company.reload.update!(driver_orders_enabled: true)
    stale = order_payload(Date.current + 1.day)
    stale[:products][0][:unit_price] = "2500"
    result = process("create_order", stale)
    assert_equal "rejected", result.operation.status
    assert_match(/precio/, result.operation.error_message)
    assert_equal 0, @company.stops.count
  end

  test "pedido rechaza identificadores inválidos antes de escribir" do
    assert_raises(ArgumentError) { process("create_order", order_payload(Date.current + 1.day), id: "sin-uuid") }
    assert_equal 0, @company.stops.count
  end

  test "venta inmediata mueve envases y no duplica al reenviar el UUID" do
    water = @company.products.find_by!(historical_key: "water_20l")
    container = water.returnable_container_type
    @customer.update!(water_balance_20l: 2)
    payload = { customer_id: @customer.id, scheduled_date: Date.current.iso8601, delivery_route_id: @route.id,
      products: [ { product_id: water.id, quantity: 2, unit_price: "5000" } ],
      container_returns: [ { container_type_id: container.id, quantity: 1 } ], payments: { cash: "10000" } }
    id = SecureRandom.uuid
    result = process("create_sale", payload, id: id)
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 3, @customer.reload.water_balance_20l
    assert_equal 1, result.operation.stop.water_container_movements.where(returnable_container_type: container).count
    assert process("create_sale", payload, id: id).idempotent_replay
    assert_equal 1, @company.stops.where(customer: @customer, scheduled_date: Date.current).count
  end

  test "venta rechaza saldo desconocido y ruta ajena sin crear visitas" do
    @customer.update!(water_account_opening_known: false)
    payload = order_payload(Date.current).merge(delivery_route_id: @route.id, payments: {})
    assert_match(/saldo/, process("create_sale", payload).operation.error_message)
    @customer.reload.update!(water_account_opening_known: true)
    other = @company.users.create!(name: "Otro", email_address: "other-opportunities@test.com", password: "password123", role: "driver")
    foreign_route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: other, status: "published")
    result = process("create_sale", payload.merge(delivery_route_id: foreign_route.id))
    assert_equal "rejected", result.operation.status
    assert_equal 0, @company.stops.count
  end

  test "venta posterior a visita realizada reabre la ruta sin alterar el cierre previo" do
    previous = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    previous.update!(status: "no_purchase", completed_at: Time.current, closed_by: @driver)
    @route.update!(status: "completed", completed_at: Time.current)
    result = process("create_sale", order_payload(Date.current).merge(delivery_route_id: @route.id, payments: {}))
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "no_purchase", previous.reload.status
    assert_equal 2, @company.stops.where(customer: @customer, scheduled_date: Date.current).count
    assert_equal "completed", @route.reload.status
    assert @route.delivery_route_events.exists?(description: "Ruta reabierta para venta espontánea")
  end

  test "perfil general conserva su flujo sin catálogo de pedidos" do
    general = Company.create!(name: "Reparto general", province_name: "Buenos Aires")
    driver = general.users.create!(name: "General", email_address: "general-opportunities@test.com", password: "password123", role: "driver")
    customer = general.customers.create!(name: "Comercio", street: "Paz", locality: @customer.locality)
    result = DriverSync::ProcessOperation.new(user: driver, params: {
      operation_id: SecureRandom.uuid, action: "create_order", payload: {
        customer_id: customer.id, scheduled_date: (Date.current + 1.day).iso8601,
        products: [ { product_id: @product.id, quantity: 1, unit_price: "2000" } ] }
    }).call
    assert_equal "rejected", result.operation.status
    assert_equal 0, general.stops.count
  end

  test "catálogo sólo expone clientes activos de la empresa cuando hay permiso" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 5000, water_price_12l: 3000)
    other.customers.create!(name: "Ajeno", street: "San Martín", locality: @customer.locality)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_opportunities_path, as: :json
    assert_response :success
    assert_equal [ @customer.id ], response.parsed_body.fetch("customers").pluck("id")
    assert_equal "2000.0", response.parsed_body.fetch("customers").first.fetch("special_prices").fetch(@product.id.to_s)
    @company.update!(driver_orders_enabled: false, driver_spontaneous_sales_enabled: false)
    get driver_opportunities_path, as: :json
    assert_response :forbidden
  end

  test "catálogo sin cambios responde 304 y evita reenviar clientes" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_opportunities_path, as: :json
    assert_response :success
    etag = response.headers.fetch("ETag")
    get driver_opportunities_path, headers: { "If-None-Match" => etag }, as: :json
    assert_response :not_modified
    assert_empty response.body
  end

  test "eliminar un precio especial antiguo invalida el catálogo" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    older = @customer.customer_products.create!(company: @company,
      product: @company.products.find_by!(historical_key: "water_20l"), special_price: 1800)
    older.update_column(:updated_at, 2.days.ago)
    get driver_opportunities_path, as: :json
    etag = response.headers.fetch("ETag")
    older.destroy!
    get driver_opportunities_path, headers: { "If-None-Match" => etag }, as: :json
    assert_response :success
    assert_not_equal etag, response.headers.fetch("ETag")
  end

  test "altas modificaciones y eliminaciones de clientes y productos invalidan el catálogo" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    assert_catalog_changed { @customer.update!(phone: "1155559999") }
    extra = nil
    assert_catalog_changed { extra = @company.customers.create!(name: "Nuevo", street: "Paz", locality: @customer.locality) }
    extra.update_column(:updated_at, 2.days.ago)
    assert_catalog_changed { extra.destroy! }
    product = nil
    assert_catalog_changed { product = @company.products.create!(name: "Otro", price: 900, sale_unit: "pack") }
    product.update_column(:updated_at, 2.days.ago)
    assert_catalog_changed { product.delete }
  end

  test "cambios de precios pedidos saldos cobros y sugerencias invalidan el catálogo" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    assert_catalog_changed { @customer.customer_products.find_by!(product: @product).update!(special_price: 2100) }
    assert_catalog_changed { @product.update!(price: 2600) }
    assert_catalog_changed do
      result = process("create_order", order_payload(Date.current + 1.day).deep_merge(products: [
        { product_id: @product.id, quantity: 1, unit_price: "2100" } ]))
      assert_equal "applied", result.operation.status, result.operation.error_message
    end
    admin = @company.users.create!(name: "Admin catálogo", email_address: "catalog-balance-admin@test.com",
      password: "password123", role: "admin")
    assert_catalog_changed do
      Water::AdjustAccount.new(customer: @customer, actor: admin, amount: 5000, direction: "debit",
        reason: "Saldo de prueba", office_request_id: SecureRandom.uuid).call
    end
    @company.update!(driver_independent_collections_enabled: true)
    assert_catalog_changed do
      result = process("collect_payment", { customer_id: @customer.id, delivery_route_id: @route.id,
        scheduled_date: Date.current.iso8601, payments: { cash: "100", transfer: "50" } })
      assert_equal "applied", result.operation.status, result.operation.error_message
    end
    @company.update!(commercial_suggestions_enabled: true)
    assert_catalog_changed do
      @company.commercial_opportunities.create!(customer: @customer, key: "catalog-test",
        source_signature: "catalog-test", kind: "replenishment", status: "pending",
        explanation: "Volver a llamar", suggested_action: "Contactar", generated_at: Time.current)
    end
  end

  private

  def assert_catalog_changed
    get driver_opportunities_path, as: :json
    old_etag = response.headers.fetch("ETag")
    yield
    get driver_opportunities_path, headers: { "If-None-Match" => old_etag }, as: :json
    assert_response :success
    assert_not_equal old_etag, response.headers.fetch("ETag")
  end

  def order_payload(date)
    { customer_id: @customer.id, scheduled_date: date.iso8601,
      products: [ { product_id: @product.id, quantity: 2, unit_price: "2000" } ], notes: "Llamar antes" }
  end

  def process(action, payload, id: SecureRandom.uuid)
    DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: id, action: action, payload: payload }).call
  end
end
