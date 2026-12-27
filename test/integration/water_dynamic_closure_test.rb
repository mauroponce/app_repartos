require "test_helper"

class WaterDynamicClosureTest < ActionDispatch::IntegrationTest
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Dinámico")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", dynamic_delivery_enabled: true, water_price_20l: 5000, water_price_12l: 3000)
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

  test "repaso previo conserva versión y permite venta parcial con cobro, envases y reintento" do
    payload = base_payload.merge(status: "partially_delivered", rescheduled_to_date: (Date.current + 1.day).iso8601)
    payload[:product_lines][1][:pending_quantity] = 2
    postponed = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "postpone_stop",
      payload: { stop_id: @stop.id, reason: "Volver por la tarde" }
    }).call
    assert_equal "applied", postponed.operation.status
    assert_equal payload[:water_visit_version], @stop.reload.water_visit_version
    closed = close(payload)
    assert_equal "applied", closed.operation.status, closed.operation.error_message
    assert_equal "partially_delivered", @stop.reload.status
    assert_nil @stop.postponed_at
    assert_equal 1, @stop.postponement_count
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    assert_equal 1, @stop.water_payments.where(method: "cash", status: "confirmed").count
    assert_equal 2, @stop.water_container_movements.count
    assert_equal 1, @stop.incidents.where(outcome: "partial").count
    assert_equal "pending", @stop.incidents.find_by!(outcome: "partial").rescheduled_stop.status
    subsequent = DriverSync::ProcessOperation.new(user: @driver, params: {
      operation_id: SecureRandom.uuid, action: "postpone_stop", payload: { stop_id: @stop.id }
    }).call.operation
    assert_equal "conflict", subsequent.status, subsequent.error_message
  end

  test "repartos rendición y cuenta muestran productos y precios históricos sin mezclar los cobros" do
    extra = @company.products.create!(name: "Producto fraccionario", price: BigDecimal("10.55"))
    token = StopProductLines::SignedProductSnapshot.issue(stop: @stop, product: extra, actor: @driver)
    payload = base_payload.merge(water_extra_confirmed: true)
    payload[:product_lines] << { product_id: extra.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "10.55", snapshot_token: token }
    result = close(payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    @soda.update!(name: "Soda nueva", price: 9999)
    post session_path, params: { email_address: @admin.email_address, password: "password123" }

    get admin_tracking_path(date: Date.current)
    assert_response :success
    assert_includes response.body, "Productos entregados"
    assert_includes response.body, "Soda"
    assert_includes response.body, "Pack descartable"
    assert_includes response.body, "Venta confirmada"
    assert_includes response.body, "20.510,55"

    get reconciliation_admin_delivery_route_path(@route)
    assert_response :success
    assert_includes response.body, "Productos entregados"
    assert_includes response.body, "Pack descartable"
    assert_includes response.body, "20.510,55"
    assert_includes response.body, "Variación neta de envases"
    assert_includes response.body, "Sifón"

    get admin_water_account_path(@customer)
    assert_response :success
    assert_includes response.body, "Ver productos y precios"
    assert_includes response.body, "Pack descartable"
    assert_includes response.body, "1.500,00"
    assert_includes response.body, "10,55"
    assert_not_includes response.body, "Soda nueva"
  end

  test "historial y exportación de productos usan cantidades y precios congelados" do
    result = close(base_payload)
    assert_equal "applied", result.operation.status, result.operation.error_message
    @soda.update!(name: "Soda nueva", price: 9999, active: false)
    @customer.update!(name: "  =1+1")
    post session_path, params: { email_address: @admin.email_address, password: "password123" }

    get admin_reports_path(from: Date.current, to: Date.current)
    assert_response :success
    assert_includes response.body, "Ventas por producto"
    assert_includes response.body, "Soda"
    assert_includes response.body, "4.500"
    assert_includes response.body, "20.500"
    assert_not_includes response.body, "Soda nueva"

    get admin_export_water_products_path(from: Date.current, to: Date.current, format: :csv)
    assert_response :success
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    soda = rows.find { |row| row["Producto"] == "Soda" }
    assert_equal "3", soda["Cantidad entregada"]
    assert_equal "1500.00", soda["Precio histórico ARS"]
    assert_equal "4500.00", soda["Subtotal ARS"]
    assert_equal "'  =1+1", soda["Cliente"]
    assert_equal 3, rows.size

    get admin_export_water_products_path(from: Date.current - 1.day, to: Date.current - 1.day, format: :csv)
    assert_response :success
    assert_equal 0, CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true).size

    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    other_route = other.delivery_routes.create!(scheduled_date: Date.current, status: "draft")
    get admin_export_water_products_path(delivery_route_id: other_route.id, format: :csv)
    assert_response :redirect
    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get admin_export_water_products_path(format: :csv)
    assert_not response.successful?
  end

  test "planificación muestra productos previstos con precios congelados y respeta el contrato de la visita" do
    only_soda = @company.stops.create!(scheduled_date: Date.current, customer: @customer,
      water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    StopProductLines::PrepareAdditional.call(only_soda)
    @soda.update!(price: 9000, active: false)
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_planning_path(date: Date.current)
    assert_response :success
    assert_includes response.body, "3 Soda (unidad)"
    assert_includes response.body, "1 Pack descartable (pack)"
    assert_includes response.body, "10.500"
    only_soda.update_column(:dynamic_delivery_required, false)
    summary = Water::OperationalProductSummary.new([ only_soda.reload ])
    assert_empty summary.planned
    assert_equal 0, summary.planned_value
  end

  test "exportaciones preservan alcance de reportes, cobros y saldos desconocidos" do
    assert_equal "applied", close(base_payload).operation.status
    other_driver = @company.users.create!(name: "Otro", email_address: "exports-driver@test.com", password: "password123", role: "driver")
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_reports_path(from: Date.current, to: Date.current, driver_id: @driver.id)
    assert_response :success
    assert_includes response.body, 'name="driver_id"'
    assert_includes response.body, "20.500"
    get admin_export_water_products_path(from: Date.current, to: Date.current, driver_id: @driver.id, report_scope: 1, format: :csv)
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal BigDecimal("20500"), rows.sum { |row| BigDecimal(row["Subtotal ARS"]) }
    get admin_export_water_products_path(from: Date.current, to: Date.current, driver_id: other_driver.id, report_scope: 1, format: :csv)
    assert_empty CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    get admin_export_water_visits_path(from: Date.current, to: Date.current, delivery_route_id: @route.id, format: :csv)
    visits = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal 1, visits.size
    assert_includes visits.first["Productos previstos"], "3 Soda"
    assert_includes visits.first["Productos entregados"], "3 Soda"
    assert_equal "15000.00", visits.first["Efectivo repartidor ARS"]
    assert_equal "20500.00", visits.first["Venta real ARS"]
    unknown_type = @company.returnable_container_types.create!(name: "Cajón")
    get admin_export_water_containers_path(format: :csv)
    containers = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    known = containers.find { |row| row["Tipo de envase"] == @type.name }
    unknown = containers.find { |row| row["Tipo de envase"] == unknown_type.name }
    assert_equal [ "3", "Conocido" ], [ known["Saldo"], known["Estado"] ]
    assert_equal [ "", "Desconocido" ], [ unknown["Saldo"], unknown["Estado"] ]
    foreign = Company.create!(name: "Ajena", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign_driver = foreign.users.create!(name: "Ajeno", email_address: "foreign-exports@test.com", password: "password123", role: "driver")
    foreign.returnable_container_types.create!(name: "Envase ajeno")
    get admin_export_water_containers_path(format: :csv)
    assert_not_includes response.body, "Envase ajeno"
    get admin_export_water_products_path(from: Date.current, to: Date.current, driver_id: foreign_driver.id, format: :csv)
    assert_redirected_to admin_water_accounts_path
  end

  test "exportación de visitas no inventa precio histórico desconocido" do
    assert_equal "applied", close(base_payload).operation.status
    @stop.stop_product_lines.find_by!(product: @soda).update_columns(unit_price: nil)
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_export_water_visits_path(from: Date.current, to: Date.current, format: :csv)
    row = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true).first
    assert_equal "", row["Venta real ARS"]
    assert_equal "No", row["Venta completa"]
    get reconciliation_admin_delivery_route_path(@route)
    assert_response :success
    assert_includes response.body, "Sin precio histórico"
  end

  test "reportes y CSV reflejan una corrección parcial sin duplicar ajustes" do
    payload = base_payload.merge(status: "partially_delivered", rescheduled_to_date: (Date.current + 1).iso8601)
    payload[:product_lines][1][:pending_quantity] = 2
    assert_equal "applied", close(payload).operation.status
    @stop.reload
    retry_stop = @stop.incidents.find_by!(outcome: "partial").rescheduled_stop
    Water::CorrectDynamicClosure.new(stop: @stop, actor: @admin, correction_id: SecureRandom.uuid,
      expected_version: @stop.water_visit_version, expected_retry_version: retry_stop.water_visit_version,
      reason: "Recuento de productos", status: "partially_delivered", quantities: { @water.id => 2, @soda.id => 2, @pack.id => 1 },
      pending_quantities: { @water.id => 0, @soda.id => 3, @pack.id => 0 }, returns: {}).call
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_reports_path(from: Date.current, to: Date.current, driver_id: @driver.id)
    assert_response :success
    assert_includes response.body, "19.000"
    get admin_export_water_products_path(from: Date.current, to: Date.current, driver_id: @driver.id, report_scope: 1, format: :csv)
    rows = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal BigDecimal("19000"), rows.sum { |row| BigDecimal(row["Subtotal ARS"]) }
    assert_equal "2", rows.find { |row| row["Producto"] == "Soda" }["Cantidad entregada"]
    get reconciliation_admin_delivery_route_path(@route)
    assert_response :success
    assert_match(/Ventas reales:.*19\.000/m, response.body)
    get admin_export_water_visits_path(from: Date.current, to: Date.current, delivery_route_id: @route.id, format: :csv)
    visits = CSV.parse(response.body.delete_prefix("\uFEFF"), col_sep: ";", headers: true)
    assert_equal 1, visits.size
    assert_equal "19000.00", visits.first["Venta real ARS"]
    assert_equal "15000.00", visits.first["Efectivo repartidor ARS"]
    assert_includes visits.first["Productos pendientes"], "3 Soda"
  end

  test "una visita manual prepara consumos y protege cambios de productos publicados" do
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    post admin_stops_path, params: { stop: { customer_id: @customer.id, scheduled_date: Date.current, water_planned_20l: 1 } }
    assert_response :redirect
    manual = @company.stops.where(customer: @customer).where.not(id: @stop.id).sole
    line = manual.stop_product_lines.find_by!(product: @soda)
    assert_equal [ 3, BigDecimal("1500"), false ], [ line.planned_quantity, line.unit_price, line.operational? ]

    get edit_admin_stop_path(manual)
    assert_response :success
    assert_includes response.body, "Otros productos previstos"
    version = manual.reload.water_visit_version
    other_line = @stop.stop_product_lines.find_by!(product: @soda)
    patch admin_stop_path(manual), params: { water_visit_version: version, product_quantities: { other_line.id => "9" }, stop: { notes: "ajena" } }
    assert_response :unprocessable_entity
    assert_equal 3, other_line.reload.planned_quantity
    assert_equal 3, line.reload.planned_quantity
    patch admin_stop_path(manual), params: { water_visit_version: version, product_quantities: { line.id => "-1" }, stop: { notes: "inválida" } }
    assert_response :unprocessable_entity
    patch admin_stop_path(manual), params: { water_visit_version: version, product_quantities: { line.id => "4" }, stop: { notes: "Ajuste" } }
    assert_response :redirect
    assert_equal 4, line.reload.planned_quantity
    assert_equal BigDecimal("1500"), line.unit_price
    assert_not_equal version, manual.reload.water_visit_version

    manual.update!(delivery_route: @route)
    version = manual.reload.water_visit_version
    patch admin_stop_path(manual), params: { water_visit_version: version, product_quantities: { line.id => "5" }, stop: { notes: "sin confirmar" } }
    assert_response :unprocessable_entity
    assert_equal 4, line.reload.planned_quantity
    patch admin_stop_path(manual), params: { water_visit_version: version, confirm_product_change: "1", product_quantities: { line.id => "5" }, stop: { notes: "confirmada" } }
    assert_response :redirect
    assert_equal 5, line.reload.planned_quantity
    patch admin_stop_path(manual), params: { water_visit_version: version, confirm_product_change: "1", product_quantities: { line.id => "6" }, stop: { notes: "vieja" } }
    assert_response :unprocessable_entity
    assert_equal 5, line.reload.planned_quantity
    assert_equal "confirmada", manual.reload.notes
    patch admin_stop_path(manual), params: { water_visit_version: manual.water_visit_version, stop: { water_planned_20l: 3 } }
    assert_response :unprocessable_entity
    assert_equal 1, manual.reload.water_planned_20l

    extra = @company.products.create!(name: "Pack especial", price: 2000, sale_unit: "pack", returnable_container_type: @type, containers_per_unit: 6)
    @customer.customer_products.create!(company: @company, product: extra, special_price: 1750)
    version = manual.reload.water_visit_version
    patch admin_stop_path(manual), params: { water_visit_version: version, confirm_product_change: "1", new_product_id: extra.id,
      new_product_quantity: "2", stop: { notes: "con pack" } }
    assert_response :redirect
    extra_line = manual.stop_product_lines.find_by!(product: extra)
    assert_equal [ 2, BigDecimal("1750"), @type.id, 6, false ],
      [ extra_line.planned_quantity, extra_line.unit_price, extra_line.returnable_container_type_id, extra_line.containers_per_unit, extra_line.operational? ]
    extra.update!(price: 3000, containers_per_unit: 2)
    assert_equal [ BigDecimal("1750"), 6 ], [ extra_line.reload.unit_price, extra_line.containers_per_unit ]
    patch admin_stop_path(manual), params: { water_visit_version: manual.reload.water_visit_version, confirm_product_change: "1",
      new_product_id: extra.id, new_product_quantity: "1", stop: { notes: "duplicado" } }
    assert_response :unprocessable_entity
    assert_equal 1, manual.stop_product_lines.where(product: extra).count
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign = other.products.create!(name: "Ajeno", price: 5)
    patch admin_stop_path(manual), params: { water_visit_version: manual.reload.water_visit_version, confirm_product_change: "1",
      new_product_id: foreign.id, new_product_quantity: "1", stop: { notes: "ajeno" } }
    assert_response :unprocessable_entity
    assert_not manual.stop_product_lines.exists?(product_id: foreign.id)
    another_customer = @company.customers.create!(name: "Otro cliente", street: "Mitre", locality: @customer.locality)
    patch admin_stop_path(manual), params: { water_visit_version: manual.reload.water_visit_version,
      stop: { customer_id: another_customer.id } }
    assert_response :unprocessable_entity
    assert_equal @customer.id, manual.reload.customer_id
  end

  test "la previsión incluye productos dinámicos con precios congelados sin inventar precios" do
    @soda.update!(price: 9999)
    summary = Water::OperationalProductSummary.new([ @stop ])
    assert_equal BigDecimal("20500"), summary.planned_value
    assert_empty summary.delivered
    @stop.update_column(:dynamic_delivery_required, false)
    assert_equal BigDecimal("10000"), Water::OperationalProductSummary.new([ @stop.reload ]).planned_value
    unknown = @company.stops.create!(scheduled_date: Date.current, customer: @customer, water_planned_20l: 1,
      water_unit_price_20l: nil, water_unit_price_12l: 3000)
    assert_nil Water::OperationalProductSummary.new([ unknown ]).planned_value
  end

  test "historial y detalle distinguen precios desconocidos y precios cero" do
    assert_equal "applied", close(base_payload).operation.status
    @stop.update_column(:water_unit_price_20l, nil)
    @stop.stop_product_lines.find_by!(product: @water).update_columns(unit_price: nil)
    @stop.stop_product_lines.find_by!(product: @soda).update_columns(unit_price: 0)
    post session_path, params: { email_address: @admin.email_address, password: "password123" }

    get admin_reports_path(from: Date.current, to: Date.current, route_id: @route.id)
    assert_response :success
    assert_includes response.body, "importe incompleto"
    assert_includes response.body, "Sin precio histórico"
    assert_match(/Venta del período:.*6\.000/m, response.body)
    assert_match(/Venta real.*6\.000.*importe incompleto/m, response.body)
    assert_match(/Soda.*?0/m, response.body)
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
    travel_to((Date.current + 1).in_time_zone(@company.time_zone).noon) do
      second = close(retry_payload)
      assert_equal "applied", second.operation.status, second.operation.error_message
    end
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

  test "administración revisa una visita dinámica y rechaza ajustes incompletos" do
    operation = close(base_payload).operation
    assert_equal "applied", operation.status
    original_payload = operation.payload.deep_dup
    counts = [ @stop.water_account_entries.count, @stop.water_container_movements.count, @stop.water_payments.count ]
    post session_path, params: { email_address: @admin.email_address, password: "password123" }

    get correction_admin_stop_path(@stop)
    assert_response :success
    assert_select "h2", text: "Cierre original"
    assert_includes response.body, "Soda"
    assert_includes response.body, "Pack descartable"
    assert_select "form[action=?]", preview_correction_admin_stop_path(@stop), count: 1
    assert_select "form[action=?]", correct_admin_stop_path(@stop), count: 0

    patch correct_admin_stop_path(@stop), params: { reason: "Recuento de entrega", status: "delivered",
      water_delivered_20l: 1, water_delivered_12l: 0, water_returned_20l: 0, water_returned_12l: 0 }
    assert_response :unprocessable_entity
    assert_equal counts, [ @stop.water_account_entries.count, @stop.water_container_movements.count, @stop.water_payments.count ]
    assert_equal original_payload, operation.reload.payload
    assert_equal 20500, @stop.reload.water_delivered_value
  end

  test "la revisión dinámica no es accesible a repartidores ni a otras empresas" do
    assert_equal "applied", close(base_payload).operation.status
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get correction_admin_stop_path(@stop)
    assert_response :redirect
    delete session_path

    other = Company.create!(name: "Otra empresa", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 500)
    other_admin = other.users.create!(name: "Otra admin", email_address: "dynamic-review-other@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: other_admin.email_address, password: "password123" }
    get correction_admin_stop_path(@stop)
    assert_response :not_found
    post preview_correction_admin_stop_path(@stop)
    assert_response :not_found
    patch correct_admin_stop_path(@stop)
    assert_response :not_found
  end

  test "la vista previa no modifica datos y una confirmación manipulada no agrega productos" do
    assert_equal "applied", close(base_payload).operation.status
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    submission = { correction_id: SecureRandom.uuid, expected_version: @stop.reload.water_visit_version,
      reason: "Corrección administrativa", status: "delivered",
      quantities: { @water.id => 1, @soda.id => 3, @pack.id => 1 }, returns: { @type.id => 0 } }
    post preview_correction_admin_stop_path(@stop), params: submission
    assert_response :success
    assert_includes response.body, "Vista previa de la corrección"
    assert_empty @stop.water_closure_corrections
    submission[:quantities][999999] = 1
    patch correct_admin_stop_path(@stop), params: submission
    assert_response :unprocessable_entity
    assert_empty @stop.water_closure_corrections
    assert_equal 20500, @stop.reload.water_delivered_value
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

  test "una visita histórica no vende productos adicionales" do
    @stop.update_column(:dynamic_delivery_required, false)
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid,
      action: "close_stop", payload: base_payload }).call
    assert_equal "rejected", result.operation.status
    assert_equal "pending", @stop.reload.status
  end

  test "el endpoint procesa un cierre dinámico habilitado por empresa" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    operation_id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: operation_id, action_type: "close_stop", payload: base_payload }, as: :json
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

  test "la API firma el precio especial y conserva la venta tras desactivar producto y empresa" do
    extra = @company.products.create!(name: "Extra", price: 800)
    @customer.customer_products.create!(company: @company, product: extra, special_price: 700, usual_quantity: 0)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    assert_response :success
    snapshot = response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog")
    assert snapshot["additional_products_enabled"]
    item = snapshot.fetch("products").find { |product| product["id"] == extra.id }
    assert_equal "700.0", item["unit_price"]
    assert item["snapshot_token"].present?
    extra.update!(price: 999, active: false)
    @company.update!(dynamic_delivery_enabled: false)
    payload = base_payload.merge(water_extra_confirmed: true)
    payload[:product_lines] << { product_id: extra.id, delivered_quantity: 1, pending_quantity: 0,
      unit_price: item["unit_price"], snapshot_token: item["snapshot_token"] }
    operation_id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: operation_id, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "applied", response.parsed_body["status"], response.parsed_body.to_s
    assert_equal 21200, @stop.reload.water_delivered_value
    assert_equal 21200, @customer.water_account_entries.find_by!(kind: "sale").amount
    assert_equal 2, @stop.water_container_movements.count
    post driver_sync_operations_path, params: { operation_id: operation_id, action_type: "close_stop", payload: payload }, as: :json
    assert response.parsed_body["idempotent_replay"]
  end

  test "la API rechaza un token alterado y conserva el payload" do
    extra = @company.products.create!(name: "Extra", price: 800)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    token = response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog").fetch("products").find { |p| p["id"] == extra.id }.fetch("snapshot_token")
    payload = base_payload
    payload[:product_lines] << { product_id: extra.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "800", snapshot_token: token + "x" }
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "conflict", response.parsed_body["status"]
    operation = @company.sync_operations.find_by!(operation_id: id)
    assert_equal token + "x", operation.payload["product_lines"].last["snapshot_token"]
    assert_equal @stop.id, operation.stop_id
    assert_empty @stop.water_account_entries
  end

  test "el rechazo transaccional conserva referencias autorizadas" do
    @customer.customer_container_balances.find_by!(returnable_container_type: @type).update_columns(opening_known: false)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: base_payload }, as: :json
    operation = @company.sync_operations.find_by!(operation_id: id)
    assert_equal "rejected", operation.status
    assert_equal [ @stop.id, @route.id ], [ operation.stop_id, operation.delivery_route_id ]
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
    assert_empty @stop.water_container_movements
    assert_empty @stop.water_payments
  end

  test "una visita dinámica rechaza el cierre histórico aunque la empresa se deshabilite" do
    @company.update!(dynamic_delivery_enabled: false)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    payload = base_payload.merge(payload_version: 2)
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "rejected", response.parsed_body["status"]
    assert_equal "pending", @stop.reload.status
  end

  test "los productos previstos desactivados siguen visibles con sus datos congelados" do
    @soda.update!(active: false, price: 9999)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    item = response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog").fetch("products").find { |p| p["id"] == @soda.id }
    assert_not item["active"]
    assert_not item["available_for_delivery"]
    assert_equal [ 3, "1500.0" ], item.values_at("planned_quantity", "unit_price")
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: base_payload }, as: :json
    assert_equal "applied", response.parsed_body["status"], response.parsed_body.to_s
  end

  test "un comprobante de otra visita o vencido se conserva para revisión" do
    extra = @company.products.create!(name: "Extra", price: 800)
    other = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    stops = response.parsed_body.fetch("routes").first.fetch("stops")
    token = stops.find { |stop| stop["id"] == other.id }.fetch("dynamic_catalog").fetch("products").find { |p| p["id"] == extra.id }.fetch("snapshot_token")
    payload = base_payload
    payload[:product_lines] << { product_id: extra.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "800", snapshot_token: token }
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "conflict", response.parsed_body["status"]
    assert_equal token, @company.sync_operations.find_by!(operation_id: id).payload["product_lines"].last["snapshot_token"]
    token = stops.find { |stop| stop["id"] == @stop.id }.fetch("dynamic_catalog").fetch("products").find { |p| p["id"] == extra.id }.fetch("snapshot_token")
    payload[:product_lines].last[:snapshot_token] = token
    travel 8.days do
      id = SecureRandom.uuid
      post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
      assert_equal "conflict", response.parsed_body["status"]
      assert_equal token, @company.sync_operations.find_by!(operation_id: id).payload["product_lines"].last["snapshot_token"]
    end
    assert_empty @stop.water_account_entries
  end

  test "un comprobante de otro repartidor no autoriza la venta" do
    extra = @company.products.create!(name: "Extra", price: 800)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    token = response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog").fetch("products").find { |p| p["id"] == extra.id }.fetch("snapshot_token")
    other = @company.users.create!(name: "Otro", email_address: "other-dynamic@test.com", password: "password123", role: "driver")
    @route.update!(driver: other)
    delete session_path
    post session_path, params: { email_address: other.email_address, password: "password123" }
    payload = base_payload
    payload[:product_lines] << { product_id: extra.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "800", snapshot_token: token }
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "conflict", response.parsed_body["status"]
    assert_empty @stop.water_account_entries
  end

  test "una incidencia inválida revierte venta pagos envases y reintento" do
    @company.incident_causes.where(code: "short").update_all(active: false)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    payload = base_payload.merge(status: "partially_delivered", rescheduled_to_date: (Date.current + 1).iso8601)
    payload[:product_lines][1][:delivered_quantity] = 1
    payload[:product_lines][1][:pending_quantity] = 2
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    operation = @company.sync_operations.find_by!(operation_id: id)
    assert_equal "rejected", operation.status
    assert_equal [ @stop.id, @route.id ], [ operation.stop_id, operation.delivery_route_id ]
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
    assert_empty @stop.water_payments
    assert_empty @stop.water_container_movements
    assert_not @company.stops.exists?(scheduled_date: Date.current + 1)
  end

  test "un reintento dinámico conserva su política al deshabilitar la empresa" do
    @company.update!(dynamic_delivery_enabled: false)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    payload = base_payload.merge(status: "partially_delivered", rescheduled_to_date: (Date.current + 1).iso8601)
    payload[:product_lines][1][:delivered_quantity] = 1
    payload[:product_lines][1][:pending_quantity] = 2
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "applied", response.parsed_body["status"], response.parsed_body.to_s
    retry_stop = @company.stops.find_by!(scheduled_date: Date.current + 1)
    assert retry_stop.dynamic_delivery_required?
    assert_equal 2, retry_stop.stop_product_lines.find_by!(product: @soda).planned_quantity
  end

  test "un error de persistencia de cobro revierte el cierre y conserva referencias" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    payload = base_payload.merge(payments: { transfer: "9999999999999.99" }, overpayment_confirmed: true, overpayment_reason: "Anticipo")
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    operation = @company.sync_operations.find_by!(operation_id: id)
    assert_equal "rejected", operation.status
    assert_equal [ @stop.id, @route.id ], [ operation.stop_id, operation.delivery_route_id ]
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
    assert_empty @stop.water_payments
    assert_empty @stop.water_container_movements
  end

  test "un comprobante y producto de otra empresa no autorizan una venta" do
    other_company = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", dynamic_delivery_enabled: true, water_price_20l: 100, water_price_12l: 100)
    other_driver = other_company.users.create!(name: "Otro", email_address: "foreign-dynamic@test.com", password: "password123", role: "driver")
    other_customer = other_company.customers.create!(name: "Otro", street: "Mitre", locality: @customer.locality)
    other_route = other_company.delivery_routes.create!(scheduled_date: Date.current, driver: other_driver, status: "published")
    other_company.stops.create!(scheduled_date: Date.current, customer: other_customer, delivery_route: other_route)
    foreign = other_company.products.create!(name: "Ajeno", price: 800)
    post session_path, params: { email_address: other_driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    token = response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog").fetch("products").find { |p| p["id"] == foreign.id }.fetch("snapshot_token")
    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    payload = base_payload
    payload[:product_lines] << { product_id: foreign.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "800", snapshot_token: token }
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "conflict", response.parsed_body["status"]
    assert_equal @stop.id, @company.sync_operations.find_by!(operation_id: id).stop_id
    assert_empty @stop.water_account_entries
  end

  test "cierre duplicado dinámico conserva ambas evidencias y se concilia sin movimientos" do
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    payload = base_payload
    first, duplicate = SecureRandom.uuid, SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: first, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "applied", response.parsed_body["status"]
    post driver_sync_operations_path, params: { operation_id: duplicate, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "conflict", response.parsed_body["status"]
    [ first, duplicate ].each do |id|
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4 #{id}"), filename: "evidencia.pdf",
        content_type: "application/pdf", identify: false,
        metadata: { rutahoy_company_id: @company.id, rutahoy_uploaded_by_id: @driver.id })
      post driver_stop_evidences_path(@stop), params: { operation_id: id, evidence_uuid: SecureRandom.uuid,
        kind: "attachment", signed_blob_id: blob.signed_id }, as: :json
      assert_response :success
    end
    rejected = @company.sync_operations.find_by!(operation_id: duplicate)
    assert_equal 1, @stop.stop_evidences.count
    assert_equal 1, rejected.sync_operation_evidences.count
    counts = [ @stop.water_account_entries.count, @stop.water_payments.count, @stop.water_container_movements.count ]
    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_sync_operation_path(rejected)
    assert_response :success
    assert_includes response.body, "Total declarado"
    assert_includes response.body, "20500.0"
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_reason: "Cierre duplicado" }
    assert_response :redirect
    assert_equal counts, [ @stop.water_account_entries.count, @stop.water_payments.count, @stop.water_container_movements.count ]
    assert_equal payload[:product_lines].as_json, rejected.reload.payload["product_lines"]
    delete session_path
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get resolutions_driver_sync_operations_path, params: { operation_ids: [ duplicate ] }, as: :json
    assert_includes response.parsed_body["resolved"], duplicate
  end

  test "cambios de catálogo posteriores conservan nombre precio tipo y factor firmados" do
    extra = @company.products.create!(name: "Pack original", price: 400, sale_unit: "pack", returnable_container_type: @type, containers_per_unit: 6)
    replacement = @company.returnable_container_types.create!(name: "Otro envase")
    special = @customer.customer_products.create!(company: @company, product: extra, special_price: 350, usual_quantity: 0)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    product = response.parsed_body.fetch("routes").first.fetch("stops").first.fetch("dynamic_catalog").fetch("products").find { |entry| entry["id"] == extra.id }
    extra.update!(name: "Pack cambiado", price: 999, returnable_container_type: replacement, containers_per_unit: 2)
    special.update!(special_price: 50)
    payload = base_payload.merge(water_extra_confirmed: true)
    payload[:product_lines] << { product_id: extra.id, delivered_quantity: 1, pending_quantity: 0, unit_price: product["unit_price"], snapshot_token: product["snapshot_token"] }
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "applied", response.parsed_body["status"], response.parsed_body.to_s
    line = @stop.stop_product_lines.find_by!(product: extra)
    assert_equal [ "Pack original", BigDecimal("350"), @type.id, 6 ], [ line.product_name, line.unit_price, line.returnable_container_type_id, line.containers_per_unit ]
    assert_equal 9, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 20850, @stop.reload.water_delivered_value
  end

  test "dos visitas offline del mismo cliente sincronizan con versiones y comprobantes originales" do
    second = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 1, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    extra = @company.products.create!(name: "Extra firmado", price: 400)
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    get driver_today_path(date: Date.current), as: :json
    stops = response.parsed_body.fetch("routes").first.fetch("stops")
    downloaded = stops.find { |entry| entry["id"] == second.id }
    product = downloaded.fetch("dynamic_catalog").fetch("products").find { |entry| entry["id"] == extra.id }
    payload = { stop_id: second.id, payload_version: 3, water_visit_version: downloaded["water_visit_version"],
      status: "delivered", water_extra_confirmed: true, payments: { cash: "0" }, product_lines: [
        { product_id: @water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "5000" },
        { product_id: extra.id, delivered_quantity: 1, pending_quantity: 0, unit_price: product["unit_price"], snapshot_token: product["snapshot_token"] }
      ], container_returns: [] }
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: base_payload }, as: :json
    assert_equal "applied", response.parsed_body["status"], response.parsed_body.to_s
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "applied", response.parsed_body["status"], response.parsed_body.to_s
    assert_equal 5400, second.reload.water_delivered_value
    assert_equal 2, @customer.water_account_entries.where(kind: "sale").count
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    assert response.parsed_body["idempotent_replay"]
    assert_equal 2, @customer.water_account_entries.where(kind: "sale").count
  end

  test "la cadena no acepta cierres de otro repartidor" do
    other = @company.users.create!(name: "Otro", email_address: "chain-other@test.com", password: "password123", role: "driver")
    other_route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: other, status: "published")
    second = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: other_route,
      water_planned_20l: 1, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    payload = { stop_id: second.id, payload_version: 3, water_visit_version: second.water_visit_version,
      status: "delivered", payments: {}, product_lines: [ { product_id: @water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "5000" } ], container_returns: [] }
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: base_payload }, as: :json
    assert_equal "applied", response.parsed_body["status"]
    delete session_path
    post session_path, params: { email_address: other.email_address, password: "password123" }
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "conflict", response.parsed_body["status"]
    assert_equal "pending", second.reload.status
  end

  test "un cambio administrativo entre visitas impide encadenar una versión vieja" do
    second = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 1, water_unit_price_20l: 5000, water_unit_price_12l: 3000)
    payload = { stop_id: second.id, payload_version: 3, water_visit_version: second.water_visit_version,
      status: "delivered", payments: {}, product_lines: [ { product_id: @water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "5000" } ], container_returns: [] }
    post session_path, params: { email_address: @driver.email_address, password: "password123" }
    post driver_sync_operations_path, params: { operation_id: SecureRandom.uuid, action_type: "close_stop", payload: base_payload }, as: :json
    assert_equal "applied", response.parsed_body["status"]
    @customer.reload.update!(notes: "Cambio administrativo")
    id = SecureRandom.uuid
    post driver_sync_operations_path, params: { operation_id: id, action_type: "close_stop", payload: payload }, as: :json
    assert_equal "conflict", response.parsed_body["status"]
    assert_equal payload[:water_visit_version], @company.sync_operations.find_by!(operation_id: id).payload["water_visit_version"]
    assert_equal "pending", second.reload.status
  end

  test "administración revisa una versión vieja sin perder la venta ni duplicar cobros o envases" do
    original = base_payload
    @customer.touch
    rejected = close(original).operation
    assert_equal "conflict", rejected.status
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    get admin_sync_operation_path(rejected)
    assert_response :success
    assert_select "input[name=confirm_current_visit]"
    version = @stop.reload.water_visit_version
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_decision: "retry",
      resolution_reason: "Se verificó la entrega y el saldo actual", reviewed_visit_version: version }
    assert_nil rejected.reload.resolved_at
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_decision: "retry",
      resolution_reason: "Se verificó la entrega y el saldo actual", reviewed_visit_version: version,
      confirm_current_visit: "1" }
    assert_equal "retry", rejected.reload.resolution_decision
    assert_equal "applied", rejected.confirmed_operation.status
    assert_equal original.deep_stringify_keys, rejected.payload
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    assert_equal 1, @stop.water_payments.count
    counts = [ @stop.water_payments.count, @stop.water_container_movements.count ]
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_decision: "retry",
      resolution_reason: "Reintento repetido", reviewed_visit_version: version, confirm_current_visit: "1" }
    assert_equal counts, [ @stop.water_payments.count, @stop.water_container_movements.count ]
  end

  test "revisión de versión desactualizada vuelve a fallar si cambió mientras administración comparaba" do
    original = base_payload
    @customer.touch
    rejected = close(original).operation
    version = @stop.reload.water_visit_version
    @customer.touch
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    patch resolve_admin_sync_operation_path(rejected), params: { resolution_decision: "retry",
      resolution_reason: "Revisión anterior", reviewed_visit_version: version, confirm_current_visit: "1" }
    assert_nil rejected.reload.resolved_at
    assert_equal "pending", @stop.reload.status
    assert_equal 0, @stop.water_payments.count
  end

  private

  def close(payload, id: SecureRandom.uuid)
    DriverSync::ProcessOperation.new(user: @driver,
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
