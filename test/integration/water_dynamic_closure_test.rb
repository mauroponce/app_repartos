require "test_helper"

class WaterDynamicClosureTest < ActionDispatch::IntegrationTest
  module ControlledDynamicClosures
    def initialize(user:, params:, allow_dynamic_products: false)
      super(user: user, params: params, allow_dynamic_products: allow_dynamic_products || Thread.current[:test_dynamic_closure])
    end
  end
  DriverSync::ProcessOperation.prepend(ControlledDynamicClosures)

  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Dinámico")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    @driver = @company.users.create!(name: "Chofer", email_address: "dynamic-closure-driver@test.com", password: "password123", role: "driver")
    @admin = @company.users.create!(name: "Admin", email_address: "dynamic-closure-admin@test.com", password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @water = @company.products.find_by!(historical_key: "water_20l")
    @type = @company.returnable_container_types.create!(name: "Sifón")
    @soda = @company.products.create!(name: "Soda", price: 1800, returnable_container_type: @type)
    @pack = @company.products.create!(name: "Pack descartable", price: 6000, sale_unit: "pack")
    @customer.customer_products.create!(company: @company, product: @soda, usual_quantity: 3, special_price: 1500)
    @customer.customer_products.create!(company: @company, product: @pack, usual_quantity: 1)
    Water::AdjustBalance.new(customer: @customer, container_type: @type, new_balance: 0, actor: @admin, reason: "Apertura", kind: "initial").call
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 2, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    StopProductLines::PrepareAdditional.call(@stop)
  end

  test "persiste venta mixta y cobro parcial de forma idempotente" do
    payload = base_payload
    id = SecureRandom.uuid
    result = close(payload, id: id)
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 20500, @stop.reload.water_delivered_value
    assert_equal 20500, @customer.water_account_entries.find_by!(kind: "sale").amount
    assert_equal 5500, @customer.water_account_balance
    assert_equal 3, @stop.stop_product_lines.find_by!(product: @soda).delivered_quantity
    assert_equal 3, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 2, @customer.reload.water_balance_20l
    assert_equal 2, @stop.water_container_movements.count
    assert close(payload, id: id).idempotent_replay
    assert_equal "conflict", close(payload).operation.status
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    audit = StopProductLines::IntegrityAudit.call(company: @company)
    assert_empty audit[:sales_mismatches]
    assert_includes audit[:additional_sales], @stop.id
    assert_empty audit[:additional_unpriced]
  end

  test "parcial crea reintento con datos congelados sin vender pendientes" do
    payload = base_payload
    payload[:status] = "partially_delivered"
    payload[:rescheduled_to_date] = (Date.current + 1).iso8601
    payload[:product_lines][1][:delivered_quantity] = 1
    payload[:product_lines][1][:pending_quantity] = 2
    payload[:payments] = { cash: "0" }
    result = close(payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    retry_stop = @company.stops.find_by!(scheduled_date: Date.current + 1)
    line = retry_stop.stop_product_lines.find_by!(product: @soda)
    assert_equal [ 2, BigDecimal("1500"), "Soda", @type.id, 1 ], [ line.planned_quantity, line.unit_price, line.product_name, line.returnable_container_type_id, line.containers_per_unit ]
    assert_not retry_stop.stop_product_lines.exists?(product: @pack)
    assert_empty retry_stop.water_account_entries
    assert_includes @stop.incidents.first.pending_merchandise_summary, "2 Soda"
    next_route = @company.delivery_routes.create!(scheduled_date: Date.current + 1, driver: @driver, status: "published")
    retry_stop.update!(delivery_route: next_route)
    retry_payload = { stop_id: retry_stop.id, payload_version: 3, water_visit_version: retry_stop.water_visit_version,
      status: "delivered", payments: { cash: "0" }, product_lines: [
        { product_id: @soda.id, delivered_quantity: 2, pending_quantity: 0, unit_price: "1500" }
      ], container_returns: [] }
    second = close(retry_payload)
    assert_equal "applied", second.operation.status, second.operation.error_message
    assert_equal 3000, retry_stop.reload.water_delivered_value
    assert_equal 3, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 2, @customer.water_account_entries.where(kind: "sale").count
  end

  test "envase sin apertura conocida revierte venta y cierre" do
    @customer.customer_container_balances.find_by!(returnable_container_type: @type).update_columns(opening_known: false)
    result = close(base_payload)
    assert_equal "rejected", result.operation.status
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
    assert_empty @stop.water_payments
    assert_empty @stop.water_container_movements
  end

  test "reprogramación conserva precio y configuración de productos previstos" do
    payload = base_payload.merge(status: "rescheduled", failure_reason: "absent", rescheduled_to_date: (Date.current + 2).iso8601,
      product_lines: [], payments: { cash: "0" })
    result = close(payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    retry_stop = @company.stops.find_by!(scheduled_date: Date.current + 2)
    line = retry_stop.stop_product_lines.find_by!(product: @soda)
    @soda.update!(price: 3000, name: "Soda modificada")
    line.reload
    assert_equal [ 3, BigDecimal("1500"), "Soda", "unit", @type.id, 1 ],
      [ line.planned_quantity, line.unit_price, line.product_name, line.sale_unit, line.returnable_container_type_id, line.containers_per_unit ]
    assert_empty retry_stop.water_account_entries
    assert_empty @stop.water_account_entries
  end

  test "producto agregado usa snapshot firmado incluso si cambia el catálogo" do
    product = @company.products.create!(name: "Pack soda", price: 1200, sale_unit: "pack", returnable_container_type: @type, containers_per_unit: 6)
    token = StopProductLines::SignedProductSnapshot.issue(stop: @stop, product: product, actor: @driver)
    product.update!(price: 5000, containers_per_unit: 2, name: "Nombre nuevo")
    payload = base_payload
    payload[:water_extra_confirmed] = true
    payload[:payments] = { cash: "0" }
    payload[:product_lines] << { product_id: product.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1200", snapshot_token: token }
    result = close(payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    line = @stop.stop_product_lines.find_by!(product: product)
    assert_equal [ "Pack soda", BigDecimal("1200"), 6 ], [ line.product_name, line.unit_price, line.containers_per_unit ]
    assert_equal 9, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 21700, @stop.reload.water_delivered_value
  end

  test "snapshot ausente o manipulado queda para revisión sin registrar venta" do
    product = @company.products.create!(name: "Extra", price: 100)
    payload = base_payload
    payload[:product_lines] << { product_id: product.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1", snapshot_token: "falso" }
    result = close(payload)
    assert_equal "conflict", result.operation.status
    assert_equal "falso", result.operation.payload["product_lines"].last["snapshot_token"]
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
  end

  test "rechaza productos y envases ajenos" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    payload = base_payload
    payload[:product_lines][1][:product_id] = other.products.first.id
    assert_equal "conflict", close(payload).operation.status
    payload = base_payload
    payload[:container_returns] = [ { container_type_id: other.returnable_container_types.first.id, quantity: 1 } ]
    assert_equal "conflict", close(payload).operation.status
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
  end

  test "corrección histórica no modifica una visita dinámica" do
    assert_equal "applied", close(base_payload).operation.status
    before = [ @customer.reload.water_balance_20l, @stop.water_account_entries.count, @stop.water_container_movements.count ]
    assert_raises(Water::CorrectClosure::InvalidCorrection) do
      Water::CorrectClosure.new(stop: @stop.reload, actor: @admin, reason: "Corregir", status: "delivered",
        delivered_20l: 1, delivered_12l: 0, returned_20l: 0, returned_12l: 0).call
    end
    assert_equal before, [ @customer.reload.water_balance_20l, @stop.water_account_entries.count, @stop.water_container_movements.count ]
  end

  test "devoluciones de tipos distintos sin venta no generan deuda" do
    Water::AdjustBalance.new(customer: @customer, container_type: @type, new_balance: 3, actor: @admin,
      reason: "Recuento confirmado", kind: "balance_correction").call
    @customer.update!(water_balance_20l: 2, water_balance_20l_known: true)
    payload = base_payload.merge(status: "no_purchase", water_visit_version: @stop.reload.water_visit_version,
      payments: { cash: "0" }, product_lines: [], container_returns: [
        { container_type_id: @type.id, quantity: 2 },
        { container_type_id: @water.returnable_container_type_id, quantity: 1 }
      ])
    result = close(payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 1, @customer.reload.water_balance_20l
    assert_equal 1, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 2, @stop.water_container_movements.count
    assert_empty @stop.water_account_entries
    assert_empty @stop.water_payments
  end

  test "sin autorización interna el contrato no vende productos adicionales" do
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: base_payload }).call
    assert_equal "rejected", result.operation.status
    assert_equal "pending", @stop.reload.status
  end

  test "el endpoint procesa un cierre dinámico sólo con autorización de prueba" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    operation_id = SecureRandom.uuid
    begin
      Thread.current[:test_dynamic_closure] = true
      post driver_sync_operations_path, params: { operation_id: operation_id, action_type: "close_stop", payload: base_payload }, as: :json
    ensure
      Thread.current[:test_dynamic_closure] = false
    end
    assert_response :success
    assert_equal "applied", response.parsed_body["status"]
    assert_equal 20500, @customer.water_account_entries.find_by!(kind: "sale").amount
    assert_equal 5500, @customer.water_account_balance
    assert_equal 2, @stop.water_container_movements.count
    assert_equal operation_id, @company.sync_operations.find_by!(stop: @stop).operation_id
  end

  test "snapshot desconocido no se reconstruye usando el catálogo actual" do
    line = @stop.stop_product_lines.find_by!(product: @soda)
    line.update_columns(container_snapshot_known: false, returnable_container_type_id: nil, containers_per_unit: nil)
    result = close(base_payload)
    assert_equal "conflict", result.operation.status
    assert_not line.reload.container_snapshot_known?
    assert_nil line.returnable_container_type_id
    assert_empty @stop.water_account_entries
    assert_equal "pending", @stop.reload.status
  end

  test "un precio diferente al firmado se conserva para revisión" do
    product = @company.products.create!(name: "Extra", price: 100)
    token = StopProductLines::SignedProductSnapshot.issue(stop: @stop, product: product, actor: @driver)
    payload = base_payload
    payload[:product_lines] << { product_id: product.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1", snapshot_token: token }
    result = close(payload)
    assert_equal "conflict", result.operation.status
    assert_equal "1", result.operation.payload["product_lines"].last["unit_price"]
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
  end

  private

  def close(payload, id: SecureRandom.uuid)
    DriverSync::ProcessOperation.new(user: @driver, allow_dynamic_products: true,
      params: { operation_id: id, action: "close_stop", payload: payload }).call
  end

  def base_payload
    { stop_id: @stop.id, payload_version: 3, water_visit_version: @stop.water_visit_version, status: "delivered",
      payments: { cash: "15000" }, product_lines: [
        { product_id: @water.id, delivered_quantity: 2, pending_quantity: 0, unit_price: "5000" },
        { product_id: @soda.id, delivered_quantity: 3, pending_quantity: 0, unit_price: "1500" },
        { product_id: @pack.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "6000" }
      ], container_returns: [] }
  end
end
