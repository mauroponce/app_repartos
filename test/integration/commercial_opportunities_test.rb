require "test_helper"

class CommercialOpportunitiesTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Señales")
    @company = Company.create!(name: "Agua señales", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, driver_orders_enabled: true,
      driver_spontaneous_sales_enabled: true, commercial_suggestions_enabled: true)
    @admin = @company.users.create!(name: "Admin", email_address: "signals-admin@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Repartidor", email_address: "signals-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente Señal", street: "Mitre", locality: locality,
      water_account_opening_known: true, latitude: -34.60, longitude: -58.38, location_status: "confirmed")
    @route = @company.delivery_routes.create!(driver: @driver, status: "published", scheduled_date: Date.current)
    [ 49, 42, 35, 28, 21, 14 ].each do |days|
      @company.stops.create!(customer: @customer, scheduled_date: Date.current - days, status: "delivered",
        water_planned_20l: 2, water_delivered_20l: 2,
        water_unit_price_20l: 1000, water_unit_price_12l: 600, completed_at: days.days.ago)
    end
    CommercialOpportunities::Refresh.new(company: @company).call
    @item = @company.commercial_opportunities.find_by!(kind: "replenishment")
    @company.stops.create!(customer: @customer, delivery_route: @route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
  end

  test "administración filtra, contacta y descarta sin crear visitas" do
    login(@admin)
    get admin_commercial_opportunities_path
    assert_response :success
    assert_select "body", text: /Cliente Señal/
    assert_select "body", text: /14 días/
    before = @company.stops.count
    patch admin_commercial_opportunity_path(@item), params: { status: "contacted" }
    assert_equal "contacted", @item.reload.status
    patch admin_commercial_opportunity_path(@item), params: { status: "dismissed" }
    assert_equal "dismissed", @item.reload.status
    assert_equal before, @company.stops.count
    CommercialOpportunities::Refresh.new(company: @company).call
    assert_equal "dismissed", @item.reload.status
  end

  test "el repartidor descarga la señal y el descarte offline se aplica una sola vez" do
    login(@driver)
    get driver_opportunities_path
    assert_response :success
    assert_equal @item.id, response.parsed_body.fetch("commercial_suggestions").first.fetch("id")
    payload = { commercial_opportunity_id: @item.id, source_signature: @item.source_signature, status: "dismissed" }
    operation_id = SecureRandom.uuid
    first = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: operation_id,
      action: "mark_commercial_opportunity", payload: payload }).call
    assert_equal "applied", first.operation.status
    assert_equal "dismissed", @item.reload.status
    assert DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: operation_id,
      action: "mark_commercial_opportunity", payload: payload }).call.idempotent_replay
    assert_equal "applied", DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "mark_commercial_opportunity", payload: payload }).call.operation.status
    get driver_opportunities_path
    assert_empty response.parsed_body.fetch("commercial_suggestions")
  end

  test "descarte offline de una jornada anterior conserva autorización e idempotencia" do
    yesterday = Date.current - 1
    old_route = @company.delivery_routes.create!(driver: @driver, status: "completed", scheduled_date: yesterday)
    @company.stops.create!(customer: @customer, delivery_route: old_route, scheduled_date: yesterday,
      status: "no_purchase", water_unit_price_20l: 1000, water_unit_price_12l: 600)
    payload = { commercial_opportunity_id: @item.id, source_signature: @item.source_signature,
      status: "dismissed", observed_date: yesterday.iso8601 }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "mark_commercial_opportunity", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "dismissed", @item.reload.status
  end

  test "pedido atribuido usa el flujo existente y no altera la visita pendiente" do
    water = @company.products.find_by!(historical_key: "water_20l")
    payload = { customer_id: @customer.id, scheduled_date: (Date.current + 2).iso8601,
      products: [ { product_id: water.id, quantity: 2, unit_price: "1000" } ],
      commercial_opportunity_id: @item.id, commercial_source_signature: @item.source_signature }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "create_order", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "converted", @item.reload.status
    assert_equal "create_order", @item.result_action
    assert_equal result.operation.stop, @item.result_stop
    assert_equal "pending", @company.stops.find_by!(customer: @customer, scheduled_date: Date.current).status
    login(@admin)
    get admin_commercial_opportunities_path(status: "converted")
    assert_response :success
    assert_select "body", text: /Pedidos desde sugerencias:.*1/m
  end

  test "venta real atribuida usa cantidades entregadas y el circuito de caja existente" do
    existing = @company.stops.find_by!(customer: @customer, scheduled_date: Date.current)
    existing.update!(status: "no_purchase", completed_at: Time.current, closed_by: @driver)
    water = @company.products.find_by!(historical_key: "water_20l")
    payload = { customer_id: @customer.id, scheduled_date: Date.current.iso8601,
      delivery_route_id: @route.id,
      products: [ { product_id: water.id, quantity: 2, unit_price: "1000" } ],
      payments: { cash: "1000" }, container_returns: [],
      commercial_opportunity_id: @item.id, commercial_source_signature: @item.source_signature }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "create_sale", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "create_sale", @item.reload.result_action
    assert_equal 2000, @item.result_stop.water_delivered_value
    assert_equal 1000, @item.result_stop.water_payments.where(method: "cash").sole.amount
    login(@admin)
    get admin_commercial_opportunities_path(status: "converted")
    assert_response :success
    assert_select "body", text: /Facturación real atribuida.*2.000/m
  end

  test "usar visita programada atribuye sólo un cierre con venta efectiva" do
    stop = @company.stops.find_by!(customer: @customer, scheduled_date: Date.current)
    stop.update!(water_planned_20l: 2)
    payload = { stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version,
      status: "delivered", water_delivered_20l: 2, water_delivered_12l: 0,
      water_returned_20l: 0, water_returned_12l: 0, payments: {},
      commercial_opportunity_id: @item.id, commercial_source_signature: @item.source_signature }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal "converted", @item.reload.status
    assert_equal "close_stop", @item.result_action
    assert_equal stop, @item.result_stop
  end

  test "otra empresa no puede consultar ni modificar la oportunidad" do
    other = Company.create!(name: "Otra agua", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, commercial_suggestions_enabled: true)
    other_admin = other.users.create!(name: "Otra admin", email_address: "signals-other@test.com", password: "password123", role: "admin")
    login(other_admin)
    patch admin_commercial_opportunity_path(@item), params: { status: "dismissed" }
    assert_response :not_found
    assert_equal "pending", @item.reload.status
  end

  test "oportunidad cercana sólo usa clientes ubicados y omite producto sin carga" do
    other = @company.customers.create!(name: "Cliente vecino", street: "Paz", locality: @customer.locality,
      latitude: -34.601, longitude: -58.381, location_status: "confirmed")
    [ 49, 42, 35, 28, 21, 14 ].each do |days|
      @company.stops.create!(customer: other, scheduled_date: Date.current - days, status: "delivered",
        water_planned_20l: 2, water_delivered_20l: 2,
        water_unit_price_20l: 1000, water_unit_price_12l: 600, completed_at: days.days.ago)
    end
    CommercialOpportunities::Refresh.new(company: @company).call
    login(@driver)
    get driver_opportunities_path
    neighbor = response.parsed_body.fetch("commercial_suggestions").find { |item| item.fetch("customer_id") == other.id }
    assert_operator neighbor.fetch("nearby_distance_km"), :>, 0
    @company.update!(load_control_mode: "strict")
    get driver_opportunities_path
    assert_empty response.parsed_body.fetch("commercial_suggestions")
    second_route = @company.delivery_routes.create!(driver: @driver, status: "published", scheduled_date: Date.current)
    water = @company.products.find_by!(historical_key: "water_20l")
    Water::RecordRouteLoad.new(route: second_route, actor: @admin, kind: "initial",
      items: [ { product_id: water.id, quantity: 2 } ], origin: "Depósito").call
    get driver_opportunities_path
    ids = response.parsed_body.fetch("commercial_suggestions").map { |item| item.fetch("customer_id") }
    assert_includes ids, other.id
    assert_not_includes ids, @customer.id
  end

  test "perfil de reparto general conserva sus rutas sin sugerencias de agua" do
    general = Company.create!(name: "Reparto general", province_name: "Buenos Aires", business_type: "general_delivery")
    admin = general.users.create!(name: "Admin general", email_address: "signals-general@test.com", password: "password123", role: "admin")
    login(admin)
    get admin_commercial_opportunities_path
    assert_response :not_found
    assert_not general.commercial_suggestions_enabled?
  end

  test "sólo sugerencias limita catálogo a clientes del recorrido o cercanos" do
    @company.update!(driver_orders_enabled: false, driver_spontaneous_sales_enabled: false)
    far = @company.customers.create!(name: "Cliente lejano", street: "Lejos", locality: @customer.locality)
    login(@driver)
    get driver_opportunities_path
    assert_response :success
    ids = response.parsed_body.fetch("customers").map { |item| item.fetch("id") }
    assert_includes ids, @customer.id
    assert_not_includes ids, far.id
    assert_empty response.parsed_body.fetch("products")
  end

  test "producto desactivado no se recomienda aunque aún exista una señal materializada" do
    @company.update!(water_20l_enabled: false)
    login(@driver)
    get driver_opportunities_path
    assert_empty response.parsed_body.fetch("commercial_suggestions")
  end

  private

  def login(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
