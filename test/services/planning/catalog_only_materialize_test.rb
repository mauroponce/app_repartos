require "test_helper"

class Planning::CatalogOnlyMaterializeTest < ActiveSupport::TestCase
  test "una empresa de agua nueva prepara productos del catálogo sin bidones predeterminados" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Catálogo")
    company = Company.create!(name: "Distribuidora", province_name: "Buenos Aires", business_type: "water_delivery",
      water_catalog_only: true, dynamic_delivery_enabled: true, water_20l_enabled: false, water_12l_enabled: false)
    assert_empty company.products
    assert_empty company.returnable_container_types

    product = company.products.create!(name: "Soda", price: 1500)
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality)
    customer.customer_products.create!(company: company, product: product, usual_quantity: 2)
    date = Date.current.next_occurring(:monday)
    company.customer_schedules.create!(customer: customer, weekday: date.cwday, interval_weeks: 1, starts_on: date)

    assert_equal 1, Planning::MaterializeDayStops.new(company: company, scheduled_date: date).call
    stop = company.stops.find_by!(customer: customer, scheduled_date: date)
    assert stop.dynamic_delivery_required?
    assert_equal 0, stop.water_planned_20l
    assert_equal 0, stop.water_planned_12l
    line = stop.stop_product_lines.find_by!(product: product)
    assert_equal 2, line.planned_quantity
    assert_equal 1500, line.unit_price

    customer.customer_products.find_by!(product: product).update!(usual_quantity: 3)
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: nil).call
    assert_equal 3, line.reload.planned_quantity
    customer.customer_products.find_by!(product: product).update!(usual_quantity: 2)
    Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: nil).call
    assert_equal 2, line.reload.planned_quantity

    admin = company.users.create!(name: "Admin", email_address: "catalog-only-#{SecureRandom.hex(4)}@test.local",
      role: "admin", password: "password123")
    payload = { "status" => "delivered", "water_extra_confirmed" => false,
      "product_lines" => [ { "product_id" => product.id, "delivered_quantity" => 2,
        "pending_quantity" => 0, "unit_price" => "1500" } ], "container_returns" => [] }
    closure = Water::DynamicClosure.new(stop: stop, payload: payload, actor: admin, sync_operation: nil)
    closure.validate!
    assert_equal 3000, closure.sale_value
    closure.apply!
    assert_equal 2, line.reload.delivered_quantity
    assert line.operational?
    assert_empty StopProductLines::IntegrityAudit.call(company: company)[:mismatched]
  end

  test "un repartidor sincroniza una venta de un producto configurado por el admin" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Catálogo")
    company = Company.create!(name: "Distribuidora", province_name: "Buenos Aires", business_type: "water_delivery",
      water_catalog_only: true, dynamic_delivery_enabled: true, water_20l_enabled: false, water_12l_enabled: false)
    product = company.products.create!(name: "Soda", price: 1500)
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    driver = company.users.create!(name: "Repartidor", email_address: "catalog-driver-#{SecureRandom.hex(4)}@test.local",
      role: "driver", password: "password123")
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published", departure_time: "08:00")
    stop = company.stops.create!(customer: customer, scheduled_date: Date.current, delivery_route: route)
    stop.stop_product_lines.create!(company: company, product: product, product_name: product.name,
      sale_unit: product.sale_unit, planned_quantity: 2, unit_price: product.price,
      container_snapshot_known: true, operational: false)
    payload = { stop_id: stop.id, payload_version: 3, water_visit_version: stop.water_visit_version,
      status: "delivered", water_extra_confirmed: false, payments: { cash: "0" },
      product_lines: [ { product_id: product.id, delivered_quantity: 2,
        pending_quantity: 0, unit_price: "1500" } ], container_returns: [] }

    result = DriverSync::ProcessOperation.new(user: driver,
      params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    assert_equal 2, stop.stop_product_lines.find_by!(product: product).delivered_quantity
    assert_equal 3000, customer.water_account_entries.find_by!(kind: "sale").amount

    admin = company.users.create!(name: "Admin", email_address: "catalog-admin-#{SecureRandom.hex(4)}@test.local",
      role: "admin", password: "password123")
    correction = Water::CorrectDynamicClosure.new(stop: stop.reload, actor: admin, correction_id: SecureRandom.uuid,
      expected_version: stop.water_visit_version, reason: "Corrección de cantidad entregada", status: "delivered",
      quantities: { product.id => 1 }, returns: {}).call
    assert_equal(-1500, correction.sale_difference)
    assert_equal 1, stop.stop_product_lines.find_by!(product: product).reload.delivered_quantity
  end

  test "una empresa existente usa el catálogo en visitas nuevas y conserva visitas anteriores" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Catálogo")
    company = Company.create!(name: "Distribuidora", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1500, water_price_12l: 900)
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_usual_20l: 2)
    old_stop = company.stops.create!(customer: customer, scheduled_date: Date.current,
      water_planned_20l: 2, water_unit_price_20l: 1500)
    assert_not old_stop.catalog_only?

    company.update_columns(water_catalog_only: true, dynamic_delivery_enabled: true)
    company.reload
    date = Date.current.next_occurring(:monday)
    company.customer_schedules.create!(customer: customer, weekday: date.cwday, interval_weeks: 1, starts_on: date)
    Planning::MaterializeDayStops.new(company: company, scheduled_date: date).call
    new_stop = company.stops.find_by!(customer: customer, scheduled_date: date)
    product = company.products.find_by!(historical_key: "water_20l")
    assert new_stop.catalog_only?
    assert new_stop.dynamic_delivery_required?
    assert_equal 0, new_stop.water_planned_20l
    assert_equal 2, new_stop.stop_product_lines.find_by!(product: product).planned_quantity

    admin = company.users.create!(name: "Admin", email_address: "catalog-migrated-#{SecureRandom.hex(4)}@test.local",
      role: "admin", password: "password123")
    payload = { "status" => "delivered", "water_extra_confirmed" => false,
      "product_lines" => [ { "product_id" => product.id, "delivered_quantity" => 2,
        "pending_quantity" => 0, "unit_price" => "1500" } ], "container_returns" => [] }
    closure = Water::DynamicClosure.new(stop: new_stop, payload: payload, actor: admin, sync_operation: nil)
    closure.validate!
    closure.apply!
    assert_equal 2, new_stop.stop_product_lines.find_by!(product: product).reload.delivered_quantity
    assert_equal 0, new_stop.reload.water_delivered_20l
    old_stop.update!(notes: "Visita previa")
    assert_equal 2, old_stop.stop_product_lines.find_by!(product: product).planned_quantity

    company.update!(driver_orders_enabled: true)
    driver = company.users.create!(name: "Repartidor", email_address: "catalog-order-#{SecureRandom.hex(4)}@test.local",
      role: "driver", password: "password123")
    order_date = Date.current + 1.day
    order = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid,
      action: "create_order", payload: { customer_id: customer.id, scheduled_date: order_date.iso8601,
        products: [ { product_id: product.id, quantity: 1, unit_price: "1500" } ] } }).call
    assert_equal "applied", order.operation.status, order.operation.error_message
    assert order.operation.stop.catalog_only?
    assert_equal 0, order.operation.stop.water_planned_20l
    assert_equal 1, order.operation.stop.stop_product_lines.find_by!(product: product).planned_quantity
  end
end
