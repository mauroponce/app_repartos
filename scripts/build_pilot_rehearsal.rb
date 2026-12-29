# Datos sintéticos sólo en una base vacía de ensayo; nunca seeds de una cuenta real.
expected = ENV.fetch("RUTAHOY_TEST_DATABASE", "")
abort "Sólo una base aislada vacía" unless Rails.env.test? && expected.match?(/\Arutahoy_test_[a-z0-9_]+\z/) &&
  ActiveRecord::Base.connection.select_value("SELECT current_database()") == expected && Company.count.zero?
ApplicationRecord.transaction do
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
company.products.create!(name: "Pack de soda", price: 4900, returnable_container_type: type, containers_per_unit: 6)
customer.customer_products.create!(company: company, product: soda, special_price: 850, usual_quantity: 2)
ContainerBalances::SetBalance.call(customer: customer, type: type, quantity: 5,
  actor: admin, reason: "Apertura sintética verificada")
Water::AdjustAccount.new(customer: customer, actor: admin, amount: 5000, direction: "debit", reason: "Apertura sintética", office_request_id: SecureRandom.uuid).call
customer.customer_schedules.create!(company: company, weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current, usual_driver: driver)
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
    { product_id: soda.id, delivered_quantity: 2, pending_quantity: 0, unit_price: "900" } ],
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
  products: [ { product_id: soda.id, quantity: 2, unit_price: "900" } ] })

type_20 = company.returnable_container_types.find_by!(historical_key: "water_20l")
type_12 = company.returnable_container_types.find_by!(historical_key: "water_12l")
unknown = company.customers.create!(name: "Inicio desconocido", street: "Paz", locality: locality)
unknown.customer_container_balances.create!(company: company, returnable_container_type: type_12,
  quantity: 0, opening_known: false, ledger_write: true)
unbacked = company.customers.create!(name: "Apertura sin respaldo", street: "Roca", locality: locality)
unbacked.customer_container_balances.create!(company: company, returnable_container_type: type_20,
  quantity: 4, opening_known: true, ledger_write: true)
partial = company.customers.create!(name: "Apertura parcial", street: "Alsina", locality: locality)
partial.customer_container_balances.create!(company: company, returnable_container_type: type_12,
  quantity: 7, opening_known: true, ledger_write: true)
partial_stop = company.stops.create!(customer: partial, scheduled_date: Date.current)
company.water_container_movements.create!(customer: partial, stop: partial_stop, returnable_container_type: type_12,
  size_liters: 12, kind: "closure", delta: 2, balance_before: 5, balance_after: 7)
ContainerBalances::SetBalance.call(customer: customer, type: type_20, quantity: 1,
  actor: admin, reason: "Conteo sintético posterior")
late_stop = company.stops.create!(customer: customer, delivery_route: second_route, scheduled_date: Date.current,
  water_planned_20l: 1, water_unit_price_20l: 1200)
late = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid,
  action: "close_stop", client_recorded_at: 2.hours.ago.iso8601, payload: {
    stop_id: late_stop.id, payload_version: 3, water_visit_version: late_stop.water_visit_version,
    status: "delivered", payments: {}, product_lines: [
      { product_id: water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1200" } ],
    container_returns: [] } }).call.operation
raise "Falta movimiento offline pendiente: #{late.error_message}" unless late.status == "applied" &&
  late_stop.water_container_movements.where(applied_to_balance: false).exists?
other = Company.create!(name: "Segunda distribuidora ficticia", province_name: "Buenos Aires", business_type: "water_delivery",
  water_price_20l: 1000, water_price_12l: 600)
other_admin = other.users.create!(name: "Admin segundo", email_address: "segundo@ensayo.invalid", password: SecureRandom.hex(24), role: "admin")
other_customer = other.customers.create!(name: "Cliente aislado", street: "Belgrano", locality: locality)
ContainerBalances::SetBalance.call(customer: other_customer,
  type: other.returnable_container_types.find_by!(historical_key: "water_20l"), quantity: 2,
  actor: other_admin, reason: "Conteo aislado confirmado")
puts "Escenario sintético: dos empresas, aperturas, movimientos, pagos, evidencias y operación offline pendiente."
end
