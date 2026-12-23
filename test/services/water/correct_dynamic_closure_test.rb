require "test_helper"

class Water::CorrectDynamicClosureTest < ActiveSupport::TestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Corrección dinámica")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery",
      dynamic_delivery_enabled: true, water_price_20l: 5000, water_price_12l: 3000)
    @driver = @company.users.create!(name: "Repartidor", email_address: "correccion-driver@test.com", password: "password123", role: "driver")
    @admin = @company.users.create!(name: "Admin", email_address: "correccion-admin@test.com", password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @water = @company.products.find_by!(historical_key: "water_20l")
    @type = @company.returnable_container_types.create!(name: "Sifón")
    @soda = @company.products.create!(name: "Soda", price: 1500, returnable_container_type: @type)
    @pack = @company.products.create!(name: "Pack", price: 2100, sale_unit: "pack", returnable_container_type: @type, containers_per_unit: 6)
    @disposable = @company.products.create!(name: "Descartable", price: 6000)
    [ @soda, @pack, @disposable ].each { |product| @customer.customer_products.create!(company: @company, product: product, usual_quantity: 1) }
    Water::AdjustBalance.new(customer: @customer, container_type: @type, new_balance: 0, actor: @admin, reason: "Apertura", kind: "initial").call
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 2, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    StopProductLines::PrepareAdditional.call(@stop)
    @quantities = { @water.id => 2, @soda.id => 3, @pack.id => 2, @disposable.id => 1 }
    @returns = { @type.id => 2 }
    payload = { stop_id: @stop.id, payload_version: 3, water_visit_version: @stop.water_visit_version, status: "delivered",
      water_extra_confirmed: true, payments: { cash: "1000" }, product_lines: @quantities.map do |id, qty|
        line = @stop.stop_product_lines.find_by!(product_id: id)
        { product_id: id, delivered_quantity: qty, pending_quantity: 0, unit_price: line.unit_price.to_s("F") }
      end, container_returns: [ { container_type_id: @type.id, quantity: 2 } ] }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    @operation = result.operation
    @stop.reload
  end

  test "reduce bidones y conserva la venta y el cobro originales" do
    version = @stop.water_visit_version
    sale = @stop.water_account_entries.find_by!(kind: "sale")
    payment = @stop.water_payments.first!
    original_payload = @operation.payload.deep_dup
    correction = correct(quantities: @quantities.merge(@water.id => 1))
    assert_equal(-5000, correction.sale_difference)
    assert_equal(-5000, correction.water_account_entries.first!.amount)
    assert_equal 1, @stop.reload.water_delivered_20l
    assert_equal(-1, correction.water_container_movements.first!.delta)
    assert_equal 24700, sale.reload.amount
    assert_equal 1000, payment.reload.amount
    assert_equal original_payload, @operation.reload.payload
    assert_not_equal version, @stop.water_visit_version
    assert_integrity
  end

  test "aumenta soda y agrupa envases compartidos con packs" do
    correction = correct(quantities: @quantities.merge(@soda.id => 4, @pack.id => 3))
    assert_equal 3600, correction.sale_difference
    assert_equal [ 7 ], correction.water_container_movements.pluck(:delta)
    assert_equal 20, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 4, @stop.stop_product_lines.find_by!(product: @soda).delivered_quantity
    assert_integrity
  end

  test "corrige descartables sin crear movimientos de envases" do
    correction = correct(quantities: @quantities.merge(@disposable.id => 2))
    assert_equal 6000, correction.sale_difference
    assert_empty correction.water_container_movements
    assert_equal 2, @stop.stop_product_lines.find_by!(product: @disposable).delivered_quantity
    assert_integrity
  end

  test "corrige devoluciones sin diferencia monetaria" do
    correction = correct(returns: { @type.id => 3 })
    assert_equal 0, correction.sale_difference
    assert_empty correction.water_account_entries
    assert_equal(-1, correction.water_container_movements.first!.delta)
    assert_equal 12, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_integrity
  end

  test "sincroniza devoluciones históricas de bidones" do
    water_type = @water.returnable_container_type
    correction = correct(returns: @returns.merge(water_type.id => 1))
    assert_equal(-1, correction.water_container_movements.find_by!(returnable_container_type: water_type).delta)
    assert_equal 1, @stop.reload.water_returned_20l
    assert_equal 1, @customer.reload.water_balance_20l
    assert_integrity
  end

  test "dos correcciones sucesivas usan el estado vigente y la solicitud repetida es idempotente" do
    id = SecureRandom.uuid
    version = @stop.water_visit_version
    args = { correction_id: id, expected_version: version, quantities: @quantities.merge(@water.id => 1) }
    first = correct(**args)
    assert_equal first.id, correct(**args).id
    assert_equal 1, @stop.water_closure_corrections.count
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(**args.merge(reason: "Otro motivo diferente")) }
    second = correct(quantities: @quantities.merge(@water.id => 1, @soda.id => 4))
    assert_equal first.after_state, second.before_state
    assert_equal 1500, second.sale_difference
    assert_equal 2, @stop.water_closure_corrections.count
    assert_integrity
  end

  test "admite sin compra y volver a entregado respetando el resultado" do
    zeros = @quantities.transform_values { 0 }
    correction = correct(status: "no_purchase", quantities: zeros, returns: { @type.id => 0 })
    assert_equal(-24700, correction.sale_difference)
    assert_equal "no_purchase", @stop.reload.status
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(status: "delivered", quantities: zeros, returns: { @type.id => 0 }) }
    correct(status: "delivered", quantities: @quantities, returns: @returns)
    assert_equal "delivered", @stop.reload.status
    assert_integrity
  end

  test "corrige una visita originalmente sin compra" do
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route,
      water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    StopProductLines::PrepareAdditional.call(stop)
    payload = { stop_id: stop.id, payload_version: 3, water_visit_version: stop.water_visit_version, status: "no_purchase",
      payments: {}, product_lines: [ { product_id: @soda.id, delivered_quantity: 0, pending_quantity: 0, unit_price: "1500" } ], container_returns: [] }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    stop.reload
    correction = Water::CorrectDynamicClosure.new(stop: stop, actor: @admin, correction_id: SecureRandom.uuid,
      expected_version: stop.water_visit_version, reason: "Corrección administrativa", status: "delivered",
      quantities: { @soda.id => 1 }, returns: {}).call
    assert_equal 1500, correction.sale_difference
    assert_equal 1, stop.stop_product_lines.find_by!(product: @soda).delivered_quantity
    assert_integrity
  end

  test "rechaza diferencias en los movimientos originales" do
    @stop.water_container_movements.where(sync_operation: @operation, returnable_container_type: @type).delete_all
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct }
    assert_empty WaterClosureCorrection.where(stop: @stop)
  end

  test "rechaza parciales, reprogramaciones y motivos insuficientes" do
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(reason: "corto") }
    %w[partially_delivered rescheduled].each do |status|
      @stop.update_column(:status, status)
      assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct }
    end
    assert_empty WaterClosureCorrection.where(stop: @stop)
  end

  test "el corrector anterior no modifica una visita dinámica aunque sólo tenga bidones" do
    stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, water_planned_20l: 1,
      water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    assert Water::CorrectClosure.dynamic?(stop)
    assert_raises(Water::CorrectClosure::InvalidCorrection) do
      Water::CorrectClosure.new(stop: stop, actor: @admin, reason: "Corrección administrativa", status: "delivered",
        delivered_20l: 1, delivered_12l: 0, returned_20l: 0, returned_12l: 0).call
    end
  end

  test "rechaza saldos insuficientes y revierte todo" do
    before = @stop.water_closure_corrections.count
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(returns: { @type.id => 100 }) }
    assert_equal before, @stop.water_closure_corrections.count
    assert_equal 13, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_integrity
  end

  test "rechaza precios desconocidos y payload original incompleto" do
    @stop.stop_product_lines.find_by!(product: @soda).update_columns(unit_price: nil)
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct }
    @stop.stop_product_lines.find_by!(product: @soda).update_columns(unit_price: 1500)
    payload = @operation.payload.deep_dup
    payload.delete("container_returns")
    @operation.update_column(:payload, payload)
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct }
    assert_empty @stop.water_closure_corrections
  end

  test "rechaza reintentos, actores ajenos, versiones antiguas y productos nuevos" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign = other.users.create!(name: "Admin ajeno", email_address: "correccion-ajeno@test.com", password: "password123", role: "admin")
    foreign_type = other.returnable_container_types.create!(name: "Ajeno")
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(actor: foreign) }
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(returns: @returns.merge(foreign_type.id => 1)) }
    @admin.update!(active: false)
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct }
    @admin.update!(active: true)
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(expected_version: "antigua") }
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct(quantities: @quantities.merge(999999 => 1)) }
    retry_stop = @company.stops.create!(scheduled_date: Date.current + 1, customer: @customer)
    @company.incidents.create!(delivery_route: @route, stop: @stop, rescheduled_stop: retry_stop,
      reported_at: Time.current, scheduled_date: Date.current, status: "in_progress", outcome: "partial",
      category: "visit", cause_name: "Reintento", reported_by_name: @driver.name, reported_by_role: "driver", driver_name: @driver.name)
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { correct }
    assert_empty @stop.water_closure_corrections
  end

  test "una falla posterior al movimiento revierte toda la transacción" do
    service = build_service(quantities: @quantities.merge(@soda.id => 4))
    service.define_singleton_method(:apply_lines!) { |_| raise "Falla simulada" }
    assert_raises(RuntimeError) { service.call }
    assert_empty WaterClosureCorrection.where(stop: @stop)
    assert_equal 13, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 3, @stop.stop_product_lines.find_by!(product: @soda).delivered_quantity
    assert_integrity
  end

  test "corrige entrega parcial y actualiza el mismo reintento sin duplicar" do
    setup_partial
    payment = @partial.water_payments.first!
    args = partial_args
    correction = Water::CorrectDynamicClosure.new(**args).call
    assert_equal(-1500, correction.sale_difference)
    assert_equal(-1, correction.water_container_movements.first!.delta)
    assert_equal 3, @retry.stop_product_lines.find_by!(product: @soda).planned_quantity
    assert_equal 1500, @retry.stop_product_lines.find_by!(product: @soda).unit_price
    assert_equal Date.current + 1, @retry.reload.scheduled_date
    assert_equal @retry.id, @incident.reload.rescheduled_stop_id
    assert_equal 1000, payment.reload.amount
    assert_equal "partially_delivered", @partial.reload.status
    assert_equal 3, @partial.stop_product_lines.find_by!(product: @soda).pending_quantity
    assert_equal "3 Soda", @incident.reload.pending_merchandise_summary
    assert_equal 2, correction.after_state["products"][@soda.id.to_s]["quantity"]
    assert_equal 3, correction.after_state["products"][@soda.id.to_s]["pending_quantity"]
    assert_equal correction.id, Water::CorrectDynamicClosure.new(**args).call.id
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) do
      Water::CorrectDynamicClosure.new(**args.merge(pending_quantities: { @soda.id => 4 })).call
    end
    assert_equal 1, @partial.water_closure_corrections.count
    assert_equal 1, @partial.water_account_entries.where(kind: "adjustment").count
    assert_equal 1, correction.water_container_movements.count
    event = @incident.incident_events.find_by!(kind: "note")
    assert_includes event.description, "Soda: 2 → 3"
    assert_equal @admin.id, event.actor_id
  end

  test "rechaza reintento realizado o publicado y versiones modificadas" do
    setup_partial
    args = partial_args
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) do
      Water::CorrectDynamicClosure.new(**args.merge(pending_quantities: { @soda.id => 0 })).call
    end
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) do
      Water::CorrectDynamicClosure.new(**args.merge(status: "delivered")).call
    end
    @retry.update!(status: "delivered")
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { Water::CorrectDynamicClosure.new(**args).call }
    @retry.update!(status: "pending")
    route = @company.delivery_routes.create!(scheduled_date: @retry.scheduled_date, status: "published", driver: @driver)
    @retry.update!(delivery_route: route)
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { Water::CorrectDynamicClosure.new(**partial_args).call }
    @retry.update!(delivery_route: nil)
    stale = partial_args
    @retry.touch
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { Water::CorrectDynamicClosure.new(**stale).call }
    stale = partial_args
    @partial.touch
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { Water::CorrectDynamicClosure.new(**stale).call }
    assert_empty @partial.water_closure_corrections
  end

  test "revierte cambios parciales ante falla y rechaza empresa ajena" do
    setup_partial
    other = Company.create!(name: "Otra parcial", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign = other.users.create!(name: "Ajeno", email_address: "parcial-ajeno@test.com", password: "password123", role: "admin")
    assert_raises(Water::CorrectDynamicClosure::InvalidCorrection) { Water::CorrectDynamicClosure.new(**partial_args.merge(actor: foreign)).call }
    service = Water::CorrectDynamicClosure.new(**partial_args)
    service.define_singleton_method(:apply_retry!) { |_| raise "Falla simulada" }
    assert_raises(RuntimeError) { service.call }
    assert_empty WaterClosureCorrection.where(stop: @partial)
    assert_equal 3, @partial.stop_product_lines.find_by!(product: @soda).delivered_quantity
    assert_equal 2, @retry.stop_product_lines.find_by!(product: @soda).planned_quantity
    assert_equal "2 Soda", @incident.reload.pending_merchandise_summary
  end

  test "revierte la corrección si falla el registro del evento" do
    setup_partial
    service = Water::CorrectDynamicClosure.new(**partial_args)
    service.define_singleton_method(:record_retry_correction!) { |*| raise "Falla de auditoría" }
    assert_raises(RuntimeError) { service.call }
    assert_empty WaterClosureCorrection.where(stop: @partial)
    assert_equal 2, @retry.reload.stop_product_lines.find_by!(product: @soda).planned_quantity
    assert_equal "2 Soda", @incident.reload.pending_merchandise_summary
    assert_empty @incident.incident_events.where(kind: "note")
  end

  private

  def setup_partial
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @partial = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route,
      water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    StopProductLines::PrepareAdditional.call(@partial)
    payload = { stop_id: @partial.id, payload_version: 3, water_visit_version: @partial.water_visit_version,
      status: "partially_delivered", rescheduled_to_date: (Date.current + 1).iso8601, water_extra_confirmed: true,
      payments: { cash: "1000" }, product_lines: [ { product_id: @soda.id, delivered_quantity: 3,
        pending_quantity: 2, unit_price: "1500" } ], container_returns: [] }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    @partial.reload
    @incident = @partial.incidents.find_by!(outcome: "partial")
    @retry = @incident.rescheduled_stop
  end

  def partial_args
    { stop: @partial.reload, actor: @admin, correction_id: SecureRandom.uuid, expected_version: @partial.water_visit_version,
      expected_retry_version: @retry.reload.water_visit_version, reason: "Corrección administrativa", status: "partially_delivered",
      quantities: { @soda.id => 2 }, pending_quantities: { @soda.id => 3 }, returns: {} }
  end

  def build_service(actor: @admin, correction_id: SecureRandom.uuid, expected_version: @stop.reload.water_visit_version,
      reason: "Corrección administrativa", status: "delivered", quantities: @quantities, returns: @returns)
    Water::CorrectDynamicClosure.new(stop: @stop, actor: actor, correction_id: correction_id, expected_version: expected_version,
      reason: reason, status: status, quantities: quantities, returns: returns)
  end

  def correct(**args)
    build_service(**args).call
  end

  def assert_integrity
    products = StopProductLines::IntegrityAudit.call(company: @company)
    %i[missing mismatched delivered_without_price sales_mismatches additional_unpriced].each { |key| assert_empty products.fetch(key), key.to_s }
    ContainerBalances::IntegrityAudit.call(company: @company).each { |key, value| assert_empty value, key.to_s }
  end
end
