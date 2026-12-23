require "application_system_test_case"

class WaterDeliveryLabelsTest < ApplicationSystemTestCase
  test "las visitas de agua distinguen venta realizada, saldo y transferencia pendiente" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Prueba PWA")
    company = Company.create!(name: "Agua PWA", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    admin = company.users.create!(name: "Admin", email_address: "labels-admin@test.com", password: "password123", role: "admin")
    driver = company.users.create!(name: "Chofer", email_address: "labels-driver@test.com", password: "password123", role: "driver")
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    cash_customer = company.customers.create!(name: "Cliente efectivo", street: "Mitre", locality: locality, water_account_opening_known: true)
    transfer_customer = company.customers.create!(name: "Cliente transferencia", street: "Belgrano", locality: locality, water_account_opening_known: true)
    pending_customer = company.customers.create!(name: "Cliente pendiente", street: "Sarmiento", locality: locality, water_account_opening_known: true)
    cash_stop = company.stops.create!(customer: cash_customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 2, water_unit_price_20l: 8000)
    transfer_stop = company.stops.create!(customer: transfer_customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 1, water_unit_price_20l: 5000)
    company.stops.create!(customer: pending_customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 1, water_unit_price_20l: 5000)
    Water::RecordPayment.new(customer: cash_customer, actor: admin, amount: 1000, method: "cash", source: "office").call
    Water::RecordPayment.new(customer: transfer_customer, actor: admin, amount: 2000, method: "cash", source: "office").call
    [ [ cash_stop, 2, "10000", "0" ], [ transfer_stop, 1, "0", "3000" ] ].each do |stop, delivered, cash, transfer|
      result = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: {
        stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version, status: "delivered",
        water_delivered_20l: delivered, payments: { cash: cash, transfer: transfer }
      } }).call
      assert_equal "applied", result.operation.status, result.operation.error_message
    end

    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path driver_today_path
    within "article", text: "Cliente efectivo" do
      assert_text "Venta realizada $16.000"
      assert_text "Saldo actual: Deuda $5.000"
      assert_no_text "Venta estimada"
      assert_no_text "Previsto:"
    end
    within "article", text: "Cliente transferencia" do
      assert_text "Venta realizada $5.000"
      assert_text "Saldo actual: Deuda $3.000"
      assert_text "Transferencias pendientes de confirmación: $3.000"
    end
    within "article", text: "Cliente pendiente" do
      assert_text "Venta estimada $5.000"
      assert_text "Cuenta al día"
    end
    Water::ReviewTransfer.new(payment: transfer_stop.water_payments.find_by!(method: "transfer"), reviewer: admin, decision: "confirmed").call
    Water::RecordPayment.new(customer: cash_customer, actor: admin, amount: 6000, method: "cash", source: "office").call
    visit driver_today_path
    within "article", text: "Cliente efectivo" do
      assert_text "Saldo actual: Saldo a favor $1.000"
    end
    within "article", text: "Cliente transferencia" do
      assert_text "Saldo actual: Cuenta al día"
      assert_no_text "Transferencias pendientes"
    end

    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    assert_text "Sin conexión"
    within "article", text: "Cliente pendiente" do
      click_button "Cerrar parada"
    end
    within "dialog[open]" do
      find("[data-driver-pwa-target='waterCash']").set("5000")
      click_button "Guardar cierre"
    end
    within "article", text: "Cliente pendiente" do
      assert_text "Venta realizada $5.000"
      assert_text "Saldo actual: Cuenta al día"
      assert_text "Sin confirmar"
    end
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: 500_000, uploadThroughput: 500_000)
  end
end
