require "test_helper"

class DriverCustomerCreationTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Alta móvil")
    @company = Company.create!(name: "Agua clientes", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, driver_customer_creation_enabled: true,
      driver_customer_recurrence_enabled: true, driver_orders_enabled: true, driver_spontaneous_sales_enabled: true)
    @driver = @company.users.create!(name: "Repartidor", email_address: "driver-new-customers@test.com",
      password: "password123", role: "driver")
    @admin = @company.users.create!(name: "Administración", email_address: "admin-new-customers@test.com",
      password: "password123", role: "admin")
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @product = @company.products.create!(name: "Pack", price: 1500, sale_unit: "pack")
  end

  test "alta idempotente queda activa y visible en administración sin inventar envases" do
    id = SecureRandom.uuid
    first = process("create_customer", customer_payload, id: id)
    assert_equal "applied", first.operation.status, first.operation.error_message
    customer = first.operation.customer
    assert_equal @driver, customer.created_by
    assert customer.active?
    assert customer.water_account_opening_known?
    assert_equal 0, customer.water_account_entries.count
    assert customer.customer_container_balances.all? { |balance| !balance.opening_known? }
    assert_equal "unlocated", customer.location_status
    assert process("create_customer", customer_payload, id: id).idempotent_replay
    assert_equal 1, @company.customers.count

    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_customers_path
    assert_response :success
    assert_includes response.body, "Alta móvil"
    assert_includes response.body, @driver.name
  end

  test "modo solo recorridos permite alta y recurrencia pero oculta el catálogo comercial" do
    @company.update!(driver_visit_only: true)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_opportunities_path, as: :json
    assert_response :success
    catalog = response.parsed_body
    assert catalog.dig("permissions", "customers")
    assert catalog.dig("permissions", "recurrence")
    assert_not catalog.dig("permissions", "sales")
    assert_empty catalog.fetch("products")
    assert_empty catalog.fetch("container_types")
    assert catalog.fetch("customers").all? { |item| item["account_balance"].nil? }

    creation = process("create_customer", customer_payload)
    assert_equal "applied", creation.operation.status, creation.operation.error_message
    other_driver = @company.users.create!(name: "Otra repartidora", email_address: "other-new-customers@test.com",
      password: "password123", role: "driver")
    schedule = process("create_schedule", { customer_id: creation.operation.customer.id,
      weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current.iso8601,
      usual_driver_id: other_driver.id })
    assert_equal "applied", schedule.operation.status, schedule.operation.error_message
    assert_equal other_driver, creation.operation.customer.customer_schedules.sole.usual_driver
    assert_equal 0, @company.water_account_entries.count
    assert_equal 0, @company.water_payments.count
  end

  test "alta offline permite una visita puntual idempotente sin venta" do
    @company.update!(driver_visit_only: true)
    creation_id = SecureRandom.uuid
    creation = process("create_customer", customer_payload, id: creation_id)
    assert_equal "applied", creation.operation.status
    visit_id = SecureRandom.uuid
    payload = { customer_id: "local:#{creation_id}", customer_creation_operation_id: creation_id,
      delivery_route_id: @route.id, scheduled_date: Date.current.iso8601 }
    visit = process("create_visit", payload, id: visit_id)
    assert_equal "applied", visit.operation.status, visit.operation.error_message
    assert_equal @route, visit.operation.stop.delivery_route
    assert_equal "pending", visit.operation.stop.status
    assert visit.operation.stop.stop_product_lines.all? { |line| line.planned_quantity.zero? }
    assert process("create_visit", payload, id: visit_id).idempotent_replay
    assert_equal "rejected", process("create_visit", payload).operation.status
    assert_equal 1, @company.stops.count
    assert_equal 0, @company.water_account_entries.count
  end

  test "alta sin coordenadas permite pedido futuro y venta posterior con precios predeterminados" do
    creation = process("create_customer", customer_payload)
    customer = creation.operation.customer
    reference = { customer_id: "local:#{creation.operation.operation_id}",
      customer_creation_operation_id: creation.operation.operation_id }
    order = process("create_order", reference.merge(scheduled_date: (Date.current + 2.days).iso8601,
      products: [ { product_id: @product.id, quantity: 1, unit_price: "1500" } ]))
    assert_equal "applied", order.operation.status, order.operation.error_message
    assert_equal customer, order.operation.stop.customer
    assert_nil order.operation.stop.delivery_route
    sale = process("create_sale", reference.merge(scheduled_date: Date.current.iso8601,
      delivery_route_id: @route.id, products: [ { product_id: @product.id, quantity: 2, unit_price: "1500" } ],
      payments: { cash: "500" }, container_returns: []))
    assert_equal "applied", sale.operation.status, sale.operation.error_message
    assert_equal "delivered", sale.operation.stop.status
    assert_equal 500, customer.water_payments.sole.amount
    assert_equal 2500, customer.water_account_balance
    assert_equal "unlocated", customer.reload.location_status
  end

  test "GPS preciso solicitado expresamente guarda ubicación confirmada" do
    result = process("create_customer", customer_payload.merge(latitude: "-34.6037", longitude: "-58.3816", gps_accuracy_meters: 8))
    customer = result.operation.customer
    assert_equal "confirmed", customer.location_status
    assert customer.location_manually_confirmed?
    assert_equal BigDecimal("-34.6037"), customer.latitude
  end

  test "GPS impreciso no confirma el domicilio y permite geocodificación posterior" do
    result = process("create_customer", customer_payload.merge(name: "", latitude: "-34.6037", longitude: "-58.3816", gps_accuracy_meters: 80))
    assert_equal "applied", result.operation.status, result.operation.error_message
    customer = result.operation.customer
    assert_equal "unlocated", customer.location_status
    assert_nil customer.coordinates
    assert_equal customer.full_address, customer.display_name
  end

  test "primera venta de agua conserva saldo inicial desconocido" do
    creation = process("create_customer", customer_payload)
    customer = creation.operation.customer
    water = @company.products.find_by!(historical_key: "water_20l")
    sale = process("create_sale", {
      customer_creation_operation_id: creation.operation.operation_id,
      customer_id: "local:#{creation.operation.operation_id}", scheduled_date: Date.current.iso8601,
      delivery_route_id: @route.id, products: [ { product_id: water.id, quantity: 1, unit_price: "1000" } ],
      payments: { cash: "1000" }, container_returns: []
    })
    assert_equal "applied", sale.operation.status, sale.operation.error_message
    assert_equal 0, customer.reload.water_balance_20l
    assert_equal [ 1 ], customer.water_container_movements.pluck(:delta)
    assert_not customer.customer_container_balances.find_by!(returnable_container_type: water.returnable_container_type).opening_known?
    assert_equal 1000, customer.water_payments.sole.amount
  end

  test "primera venta de soda admite devoluciones sin saldo previo" do
    type = @company.returnable_container_types.create!(name: "Sifón")
    soda = @company.products.create!(name: "Soda", price: 1200, sale_unit: "unit",
      returnable_container_type: type)
    creation = process("create_customer", customer_payload)
    customer = creation.operation.customer
    reference = { customer_creation_operation_id: creation.operation.operation_id,
      customer_id: "local:#{creation.operation.operation_id}", scheduled_date: Date.current.iso8601,
      delivery_route_id: @route.id, products: [ { product_id: soda.id, quantity: 2, unit_price: "1200" } ],
      payments: {}, container_returns: [] }
    sale = process("create_sale", reference)
    assert_equal "applied", sale.operation.status, sale.operation.error_message
    assert_equal 2, customer.customer_container_balances.find_by!(returnable_container_type: type).quantity
    assert_not customer.customer_container_balances.find_by!(returnable_container_type: type).opening_known?
    assert_equal [ 2 ], customer.water_container_movements.pluck(:delta)
    another = process("create_sale", reference.merge(container_returns: [ { container_type_id: type.id, quantity: 1 } ]))
    assert_equal "applied", another.operation.status, another.operation.error_message
    assert_equal 1, Water::VisitReturns.new(@company).for_stop(another.operation.stop)[type.id]
    excess = process("create_sale", reference.merge(container_returns: [ { container_type_id: type.id, quantity: 10 } ]))
    assert_equal "applied", excess.operation.status, excess.operation.error_message
  end

  test "alta offline seguida de primera venta y cobranza conserva la jornada" do
    @company.update!(driver_independent_collections_enabled: true)
    date = Date.current - 1.day
    @route.update!(scheduled_date: date)
    recorded_at = date.in_time_zone(@company.time_zone).change(hour: 16).iso8601
    creation_id = SecureRandom.uuid
    creation = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: creation_id, action: "create_customer", payload: customer_payload,
      client_recorded_at: recorded_at
    }).call.operation
    assert_equal "applied", creation.status
    customer_ref = { customer_id: "local:#{creation_id}", customer_creation_operation_id: creation_id }
    sale = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "create_sale", client_recorded_at: recorded_at,
      payload: customer_ref.merge(scheduled_date: date.iso8601, delivery_route_id: @route.id,
        products: [ { product_id: @product.id, quantity: 2, unit_price: "1500" } ],
        payments: {}, container_returns: [])
    }).call.operation
    assert_equal "applied", sale.status, sale.error_message
    collection = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "collect_payment", client_recorded_at: recorded_at,
      payload: customer_ref.merge(scheduled_date: date.iso8601, delivery_route_id: @route.id,
        payments: { cash: "500", transfer: "0" })
    }).call.operation
    assert_equal "applied", collection.status, collection.error_message
    assert_equal 2500, creation.customer.water_account_balance
    assert_equal date, sale.stop.scheduled_date
    assert_equal date, collection.delivery_route.scheduled_date
    assert_equal date, creation.customer.water_payments.sole.received_at.in_time_zone(@company.time_zone).to_date
  end

  test "geocodificación automática completa un cliente sin ubicación y respeta cambios posteriores" do
    result = process("create_customer", customer_payload)
    customer = result.operation.customer
    candidate = Geocoding::LocationiqClient::Candidate.new(latitude: -34.6, longitude: -58.4,
      location_status: "confirmed", precise: true)
    client = Object.new
    client.define_singleton_method(:configured?) { true }
    client.define_singleton_method(:forward_geocode) { |**_args| [ candidate ] }
    DriverCustomerGeocodingJob.perform_now(customer.id, locationiq_client: client)
    assert_equal "confirmed", customer.reload.location_status
    assert_equal BigDecimal("-34.6"), customer.latitude
  end

  test "coincidencias por teléfono o nombre y domicilio requieren elegir o confirmar" do
    existing = @company.customers.create!(name: "Ana Pérez", street: "Belgrano", locality: @locality,
      phone: "11 5555 3333", water_account_opening_known: true)
    result = process("create_customer", customer_payload.merge(phone: "1155553333"))
    assert_equal "rejected", result.operation.status
    assert_equal [ existing.id ], result.operation.payload.fetch("duplicate_candidate_ids")
    assert_equal 1, @company.customers.count
    distinct = process("create_customer", customer_payload.merge(phone: "1155553333", duplicate_confirmed: true))
    assert_equal "applied", distinct.operation.status
    assert_equal 2, @company.customers.count
  end

  test "recurrencia requiere permiso y no duplica el mismo día" do
    creation = process("create_customer", customer_payload)
    payload = { customer_creation_operation_id: creation.operation.operation_id,
      weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current.iso8601 }
    first = process("create_schedule", payload)
    assert_equal "applied", first.operation.status, first.operation.error_message
    schedule = creation.operation.customer.customer_schedules.sole
    assert_equal @driver, schedule.usual_driver
    assert_equal "rejected", process("create_schedule", payload).operation.status
    @company.reload.update!(driver_customer_recurrence_enabled: false)
    assert_equal "rejected", process("create_schedule", payload.merge(weekday: (Date.current.cwday % 7) + 1)).operation.status
  end

  test "recurrencia guardada offline puede sincronizar después de cambiar de jornada" do
    creation = process("create_customer", customer_payload)
    result = process("create_schedule", { customer_creation_operation_id: creation.operation.operation_id,
      weekday: Date.current.cwday, interval_weeks: 2, starts_on: Date.yesterday.iso8601 })
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal Date.yesterday, creation.operation.customer.customer_schedules.sole.starts_on
  end

  test "permisos y aislamiento se aplican en servidor" do
    foreign = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    foreign_customer = foreign.customers.create!(name: "Ajeno", street: "Paz", locality: @locality)
    result = process("create_customer", customer_payload.merge(locality_id: foreign_customer.locality_id))
    assert_equal "applied", result.operation.status
    refute_equal foreign_customer.company_id, result.operation.customer.company_id
    foreign_order = process("create_order", { customer_id: foreign_customer.id,
      scheduled_date: (Date.current + 1.day).iso8601,
      products: [ { product_id: @product.id, quantity: 1, unit_price: "1500" } ] })
    assert_equal "rejected", foreign_order.operation.status
    assert_equal 0, @company.stops.count
    other_locality = Locality.create!(province_code: "AR-X", province_name: "Córdoba", name: "Localidad ajena")
    assert_equal "rejected", process("create_customer", customer_payload.merge(name: "Fuera", locality_id: other_locality.id)).operation.status
    @company.reload.update!(driver_customer_creation_enabled: false)
    assert_equal "rejected", process("create_customer", customer_payload.merge(name: "Otro")).operation.status
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_customer_location_path, params: customer_payload.slice(:street, :locality_id), as: :json
    assert_response :forbidden
  end

  test "la búsqueda de ubicación sólo acepta localidades de la empresa" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_customer_location_path, params: { street: "Belgrano", locality_id: -1 }, as: :json
    assert_response :unprocessable_entity
  end

  private

  def customer_payload
    { name: "María Sol", street: "Belgrano", street_number: "123", locality_id: @locality.id,
      phone: "1144443333", address_details: "Depto 2", notes: "Tocar timbre" }
  end

  def process(action, payload, id: SecureRandom.uuid)
    DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: id, action: action, payload: payload }).call
  end
end
