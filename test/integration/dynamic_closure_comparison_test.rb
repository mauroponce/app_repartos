require "test_helper"

class DynamicClosureComparisonTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Comparación dinámica")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600)
    @driver = @company.users.create!(name: "Chofer", email_address: "compare-driver@test.com", password: "Password123!", role: "driver")
    @admin = @company.users.create!(name: "Admin", email_address: "compare-admin@test.com", password: "Password123!", role: "admin")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 1, water_unit_price_20l: 1000)
    @product = @company.products.find_by!(historical_key: "water_20l")
    @type = @product.returnable_container_type
  end

  test "comparación conserva datos y conciliar no duplica movimientos" do
    common = { stop_id: @stop.id, status: "delivered", water_visit_version: @stop.water_visit_version, payments: { cash: "500", transfer: "0" } }
    original = submit(common.merge(payload_version: 2, water_delivered_20l: 1, water_returned_20l: 0))
    assert_equal "applied", original.status
    duplicate = submit(common.merge(payload_version: 3, product_lines: [ { product_id: @product.id, delivered_quantity: 2, pending_quantity: 0, unit_price: "999" } ],
      container_returns: [ { container_type_id: @type.id, quantity: 1 } ]))
    assert_equal "conflict", duplicate.status
    counts = [ @company.water_account_entries.count, @company.water_payments.count, @company.water_container_movements.count ]
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
    get admin_sync_operation_path(duplicate)
    assert_response :success
    assert_select "h2", text: "Productos y envases declarados"
    assert_select "div", text: /Producto ##{@product.id}.*Diferente/m
    assert_select "div", text: /Precio: 999/m
    assert_select "div", text: /Envase ##{@type.id}.*Diferente/m
    patch resolve_admin_sync_operation_path(duplicate), params: { resolution_reason: "Visita ya registrada" }
    assert_response :redirect
    assert_equal counts, [ @company.water_account_entries.count, @company.water_payments.count, @company.water_container_movements.count ]
    assert_equal original.id, duplicate.reload.confirmed_operation_id
    assert_equal "999", duplicate.payload["product_lines"].first["unit_price"]
  end

  test "comparación conserva entradas duplicadas y no revela nombres de otra empresa" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign = other.products.create!(name: "Nombre privado", price: 12)
    entries = [ { "product_id" => foreign.id, "delivered_quantity" => 1 }, { "product_id" => foreign.id, "delivered_quantity" => 2 } ]
    op = Struct.new(:payload).new({ "product_lines" => entries, "container_returns" => [] })
    comparison = DriverSync::ClosureComparison.call(company: @company, confirmed: nil, rejected: op)
    row = comparison[:products].sole
    assert_equal 2, row[:rejected].length
    assert_not_includes row[:name], "Nombre privado"
  end

  test "representaciones numéricas equivalentes no se marcan como diferencias" do
    left = Struct.new(:payload).new({ "product_lines" => [ { "product_id" => @product.id, "delivered_quantity" => 1,
      "pending_quantity" => 0, "unit_price" => "1000.00" } ], "container_returns" => [ { "container_type_id" => @type.id, "quantity" => 1 } ] })
    right = Struct.new(:payload).new({ "product_lines" => [ { "product_id" => @product.id.to_s, "delivered_quantity" => "1",
      "pending_quantity" => "0", "unit_price" => "1000" } ], "container_returns" => [ { "container_type_id" => @type.id, "quantity" => "1" } ] })
    result = DriverSync::ClosureComparison.call(company: @company, confirmed: left, rejected: right)
    assert_not result[:products].sole[:different]
    assert_not result[:returns].sole[:different]
    assert_equal BigDecimal("1000"), result[:totals][:confirmed]
  end

  test "precio histórico ausente queda incompleto sin reconstruirse" do
    left = Struct.new(:payload).new({ "water_delivered_20l" => 1, "water_pending_20l" => 0 })
    right = Struct.new(:payload).new({ "product_lines" => [ { "product_id" => @product.id, "delivered_quantity" => 1,
      "pending_quantity" => 0, "unit_price" => "1000" } ], "container_returns" => [] })
    result = DriverSync::ClosureComparison.call(company: @company, confirmed: left, rejected: right)
    assert_not result[:products].sole[:different]
    assert result[:products].sole[:incomplete]
    assert_nil result[:totals][:confirmed]
  end

  test "compara nombres declarados sin reconstruirlos del catálogo actual" do
    left = Struct.new(:payload).new({ "product_lines" => [ { "product_id" => @product.id, "name" => "Nombre anterior", "delivered_quantity" => 1, "unit_price" => "1000" } ] })
    right = Struct.new(:payload).new({ "product_lines" => [ { "product_id" => @product.id, "name" => "Otro nombre", "delivered_quantity" => 1, "unit_price" => "1000" } ] })
    row = DriverSync::ClosureComparison.call(company: @company, confirmed: left, rejected: right)[:products].sole
    assert row[:different]
    assert_equal "Nombre anterior", row[:confirmed].sole["name"]
    assert_equal "Otro nombre", row[:rejected].sole["name"]
  end

  private

  def submit(payload)
    DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call.operation
  end
end
