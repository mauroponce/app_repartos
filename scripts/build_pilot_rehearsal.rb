# Datos sintéticos sólo en una base vacía de ensayo; nunca seeds de una cuenta real.
expected = ENV.fetch("RUTAHOY_TEST_DATABASE", "")
abort "Sólo una base aislada vacía" unless Rails.env.test? && expected.match?(/\Arutahoy_test_[a-z0-9_]+\z/) &&
  ActiveRecord::Base.connection.select_value("SELECT current_database()") == expected && Company.count.zero?
locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Ensayo piloto")
company = Company.create!(name: "Distribuidora ficticia de ensayo", province_name: "Buenos Aires", business_type: "water_delivery",
  dynamic_delivery_enabled: true, water_price_20l: 1200, water_price_12l: 800, driver_independent_collections_enabled: true,
  driver_orders_enabled: true, driver_customer_creation_enabled: true, driver_customer_recurrence_enabled: true, load_control_mode: "informative")
admin = company.users.create!(name: "Admin ensayo", email_address: "admin@ensayo.invalid", password: SecureRandom.hex(24), role: "admin")
driver = company.users.create!(name: "Chofer ensayo", email_address: "chofer@ensayo.invalid", password: SecureRandom.hex(24), role: "driver")
customer = company.customers.create!(name: "Cliente ficticio", street: "Mitre", locality: locality, water_account_opening_known: true)
water = company.products.find_by!(historical_key: "water_20l")
type = company.returnable_container_types.create!(name: "Sifón")
soda = company.products.create!(name: "Soda", price: 900, returnable_container_type: type, containers_per_unit: 1)
customer.customer_products.create!(company: company, product: soda, special_price: 850, usual_quantity: 2)
Water::AdjustBalance.new(customer: customer, container_type: type, new_balance: 5, actor: admin, reason: "Apertura sintética", kind: "initial").call
Water::AdjustAccount.new(customer: customer, actor: admin, amount: 5000, direction: "debit", reason: "Apertura sintética", office_request_id: SecureRandom.uuid).call
customer.customer_schedules.create!(company: company, weekday: Date.current.wday, interval_weeks: 1, starts_on: Date.current, usual_driver: driver)
route = company.delivery_routes.create!(driver: driver, scheduled_date: Date.current, status: "published")
Water::RecordRouteLoad.new(route: route, actor: admin, kind: "initial", origin: "Depósito", items: [ { product_id: soda.id, quantity: 10 }, { product_id: water.id, quantity: 10 } ]).call
stop = company.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current,
  water_planned_20l: 1, water_unit_price_20l: 1200, water_unit_price_12l: 800)
StopProductLines::PrepareAdditional.call(stop)
process = ->(action, payload) do
  result = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: action, payload: payload, client_recorded_at: Time.current.iso8601 }).call.operation
  raise "#{action}: #{result.error_message}" unless result.status == "applied"
  result
end
operation = process.call("close_stop", { stop_id: stop.id, payload_version: 3, water_visit_version: stop.water_visit_version,
  status: "delivered", payments: { cash: "1000" }, product_lines: [
    { product_id: water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1200" },
    { product_id: soda.id, delivered_quantity: 2, pending_quantity: 0, unit_price: "850" } ],
  container_returns: [ { container_type_id: type.id, quantity: 1 } ] })
company.stop_evidences.create!(stop: stop, uploaded_by: driver, kind: "attachment", operation_id: operation.operation_id,
  evidence_uuid: SecureRandom.uuid, file: { io: StringIO.new("%PDF-1.4\nevidencia sintética de visita"), filename: "visita.pdf", content_type: "application/pdf" })
collection = process.call("collect_payment", { customer_id: customer.id, delivery_route_id: route.id,
  scheduled_date: Date.current.iso8601, payments: { transfer: "500", cash: "0" }, reference: "Ensayo" })
blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\ncomprobante sintético"), filename: "ensayo.pdf", content_type: "application/pdf", service_name: "test",
  metadata: { rutahoy_company_id: company.id, rutahoy_uploaded_by_id: driver.id })
DriverSync::ReceiptResolution.receive!(operation: collection, blob: blob, evidence_uuid: SecureRandom.uuid)
rejected = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "collect_payment",
  payload: collection.payload.deep_merge("payments" => { "transfer" => "10000" }) }).call.operation
raise "Falta rechazo sintético" unless rejected.status == "rejected"
original_file = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\ncomprobante sintético pendiente"), filename: "pendiente.pdf", content_type: "application/pdf", service_name: "test")
DriverSync::ReceiptResolution.receive!(operation: rejected, blob: original_file, evidence_uuid: SecureRandom.uuid)
route.create_route_reconciliation!(company: company, confirmed_by: admin, expected_cash: 1000, counted_cash: 1000,
  difference: 0, collected_total: 1000, collections_snapshot: RouteReconciliation.snapshot_for(route.stops.to_a, route: route), confirmed_at: Time.current)
second_route = company.delivery_routes.create!(driver: driver, scheduled_date: Date.current, status: "published")
second = company.stops.create!(customer: customer, delivery_route: second_route, scheduled_date: Date.current, window_start: "10:00", window_end: "15:00")
process.call("postpone_stop", { stop_id: second.id, suggested_time: "14:35", reason: "Repaso sintético" })
process.call("create_order", { customer_id: customer.id, scheduled_date: (Date.current + 2).iso8601,
  products: [ { product_id: soda.id, quantity: 2, unit_price: "850" } ] })
puts "Escenario sintético creado: venta, cobros, precios, cuenta, soda retornable, carga, rendición, pedido y repaso."
