require "application_system_test_case"

class WaterDynamicAdminTest < ApplicationSystemTestCase
  test "administración consulta una venta con productos dinámicos y precio congelado" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Administración dinámica")
    company = Company.create!(name: "Agua dinámica", province_name: "Buenos Aires", business_type: "water_delivery",
      dynamic_delivery_enabled: true, water_price_20l: 1000, water_price_12l: 500)
    admin = company.users.create!(name: "Admin", email_address: "admin-dinamico@test.com", password: "password123", role: "admin")
    driver = company.users.create!(name: "Repartidor", email_address: "repartidor-dinamico@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente dinámico", street: "Mitre", locality: locality, water_account_opening_known: true)
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    product = company.products.create!(name: "Pack agua", price: 700, sale_unit: "pack")
    customer.customer_products.create!(company: company, product: product, usual_quantity: 1)
    stop = company.stops.create!(scheduled_date: Date.current, customer: customer, delivery_route: route,
      water_planned_20l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 500)
    StopProductLines::PrepareAdditional.call(stop)
    water = company.products.find_by!(historical_key: "water_20l")
    result = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: stop.id, payload_version: 3, water_visit_version: stop.water_visit_version, status: "delivered",
        payments: { cash: "400", transfer: "200" }, product_lines: [
          { product_id: water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1000" },
          { product_id: product.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "700" }
        ], container_returns: [] } }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    product.update!(name: "Pack renombrado", price: 1200)

    page.driver.browser.manage.window.resize_to(1280, 800)
    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path, wait: 20
    visit admin_tracking_path(date: Date.current)
    within "#tracking-stop-#{stop.id}" do
      assert_text "Pack agua"
      assert_text "Transferencia a confirmar"
    end
    assert_text "Venta confirmada"
    page.save_screenshot(Rails.root.join("tmp/5b-repartos.png")) if ENV["CAPTURE_5B"] == "1"
    visit reconciliation_admin_delivery_route_path(route)
    assert_text "Pack agua: 1 (pack)"
    assert_text "Efectivo esperado"
    page.save_screenshot(Rails.root.join("tmp/5b-rendicion.png")) if ENV["CAPTURE_5B"] == "1"
    visit history_admin_customer_path(customer)
    assert_text "Entrega realizada"
    find(".wa-history-event", text: "Entrega realizada").find("summary").click
    assert_text "Pack agua (pack) · $700,00"
    assert_no_text "Pack renombrado"
    assert_text "Transferencia"
    page.save_screenshot(Rails.root.join("tmp/5b-cuenta.png")) if ENV["CAPTURE_5B"] == "1"

    visit admin_reports_path(from: Date.current, to: Date.current)
    assert_text "Ventas por producto"
    assert_text "Pack agua"
    assert_no_text "Pack renombrado"
    assert_button "Exportar productos (CSV)"
    page.save_screenshot(Rails.root.join("tmp/5c-historial.png")) if ENV["CAPTURE_5C"] == "1"

    manual = company.stops.create!(scheduled_date: Date.current, customer: customer,
      water_planned_20l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 500)
    StopProductLines::PrepareAdditional.call(manual)
    line = manual.stop_product_lines.find_by!(product: product)
    visit edit_admin_stop_path(manual)
    assert_text "Otros productos previstos"
    page.save_screenshot(Rails.root.join("tmp/5b-planificacion.png")) if ENV["CAPTURE_5B"] == "1"
    find("input[name='product_quantities[#{line.id}]']").set("2")
    click_button "Guardar parada"
    assert_text "Parada actualizada", wait: 20
    assert_equal 2, line.reload.planned_quantity
  end
end
