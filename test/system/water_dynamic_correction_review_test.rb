require "application_system_test_case"

class WaterDynamicCorrectionReviewTest < ApplicationSystemTestCase
  test "administración revisa productos y movimientos sin poder modificar el cierre dinámico" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Revisión")
    company = Company.create!(name: "Agua revisión", province_name: "Buenos Aires", business_type: "water_delivery",
      dynamic_delivery_enabled: true, water_price_20l: 1000, water_price_12l: 500)
    admin = company.users.create!(name: "Admin", email_address: "review-admin@test.com", password: "password123", role: "admin")
    driver = company.users.create!(name: "Chofer", email_address: "review-driver@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente revisión", street: "Mitre", locality: locality, water_account_opening_known: true)
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    product = company.products.create!(name: "Producto descartable", price: 700)
    customer.customer_products.create!(company: company, product: product, usual_quantity: 1)
    stop = company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      water_planned_20l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 500)
    StopProductLines::PrepareAdditional.call(stop)
    water = company.products.find_by!(historical_key: "water_20l")
    result = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: stop.id, payload_version: 3, water_visit_version: stop.water_visit_version, status: "delivered",
        payments: { cash: "0" }, product_lines: [
          { product_id: water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1000" },
          { product_id: product.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "700" }
        ], container_returns: [] } }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    product.update!(name: "Nombre actualizado", price: 900)

    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path, wait: 20
    visit correction_admin_stop_path(stop)
    assert_text "Producto descartable"
    assert_no_text "Nombre actualizado"
    assert_text "Precio histórico: $700,00"
    assert_text "todavía no está disponible"
    assert_no_button "Registrar corrección"
    assert_equal 1700, stop.reload.water_delivered_value
  end
end
