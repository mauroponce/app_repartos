require "application_system_test_case"

class WaterDeliveryLabelsTest < ApplicationSystemTestCase
  test "selectores muestran el resultado correcto al cerrar dos visitas consecutivas" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Selectores PWA")
    company = Company.create!(name: "Agua selectores", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 8000, water_price_12l: 4000)
    driver = company.users.create!(name: "Chofer", email_address: "selectors-driver@test.com", password: "password123", role: "driver")
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    [ "Cliente parcial", "Cliente entregado" ].each do |name|
      customer = company.customers.create!(name: name, street: "Mitre", locality: locality, water_account_opening_known: true)
      company.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 2, water_unit_price_20l: 8000)
    end
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path driver_today_path
    open_driver_visit "Cliente parcial"
    within "article" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "Entrega parcial").click
      assert_equal "partially_delivered", find("[data-driver-pwa-target='statusInput']", visible: :all).value
      assert_text "Entrega parcial"
      find("[data-driver-pwa-target='waterDelivered20']").set("1")
      find("[data-driver-pwa-target='waterPending20']").set("1")
      page.execute_script("const input = document.querySelector('[data-driver-pwa-target=rescheduleDate]'); input.value = arguments[0]; input.dispatchEvent(new Event('change', { bubbles: true }));", (Date.current + 1.day).iso8601)
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "1 de 2 resueltas"
    check "Ver realizadas"
    open_driver_visit "Cliente parcial"
    within "article" do
      assert_text "Entrega parcial"
    end
    open_driver_visit "Cliente entregado"
    within "article" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      select = find("[data-driver-pwa-target='statusInput']", visible: :all)
      assert_equal "delivered", select.value
      assert_equal "Entregado", select.sibling(".rh-cselect-trigger").text
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "2 de 2 resueltas"
    open_driver_visit "Cliente entregado"
    within "article" do
      assert_text "Entregado"
    end
  end

  test "la revisión de un cierre rechazado sincroniza resultado y motivo visibles" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Revisión PWA")
    company = Company.create!(name: "Agua revisión", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 8000, water_price_12l: 4000)
    driver = company.users.create!(name: "Chofer", email_address: "review-selectors@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente revisión", street: "Mitre", locality: locality)
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = company.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 1, water_unit_price_20l: 8000)
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path driver_today_path
    assert_text "Cliente revisión"
    page.driver.browser.execute_async_script <<~JS, stop.id, SecureRandom.uuid
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.enqueueOperation({ operation_id: arguments[1], action_type: 'close_stop', sync_state: 'rejected', error_message: 'Revisar', created_at: Date.now(), payload: { stop_id: arguments[0], status: 'not_delivered', failure_reason: 'other', driver_notes: 'No pudo recibir la entrega', payments: {} } });
        done();
      }).catch(error => done(String(error)));
    JS
    visit driver_today_path
    open_driver_visit "Cliente revisión"
    click_button "Revisar cierre"
    within "dialog[open]" do
      result = find("[data-driver-pwa-target='statusInput']", visible: :all)
      reason = find("[data-driver-pwa-target='failureReason']", visible: :all)
      assert_equal "not_delivered", result.value
      assert_equal "No entregado", result.sibling(".rh-cselect-trigger").text
      assert_equal "other", reason.value
      assert_equal "Otro motivo", reason.sibling(".rh-cselect-trigger").text
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_text "Al día", wait: 15
    assert_equal "not_delivered", stop.reload.status
    assert_equal "other", stop.failure_reason
    assert_equal 1, company.sync_operations.where(action: "close_stop", status: "applied").count
  end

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
    pending_stop = company.stops.create!(customer: pending_customer, delivery_route: route, scheduled_date: Date.current, water_planned_20l: 1, water_unit_price_20l: 5000)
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
    open_driver_visit "Cliente efectivo"
    within "article" do
      assert_text "Venta realizada $16.000"
      assert_text "Saldo actual: Deuda $5.000"
      assert_no_text "Venta estimada"
      assert_no_text "Previsto:"
    end
    open_driver_visit "Cliente transferencia"
    within "article" do
      assert_text "Venta realizada $5.000"
      assert_text "Saldo actual: Deuda $3.000"
      assert_text "Transferencias pendientes de confirmación: $3.000"
    end
    open_driver_visit "Cliente pendiente"
    within "article" do
      assert_text "Consumo habitual"
      assert_text "1 × 20 L"
      assert_text "Deuda actual"
    end
    estimate = page.evaluate_script("window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller=driver-pwa]'), 'driver-pwa').findStop(#{pending_stop.id}).estimated_sale")
    assert_equal 5000, estimate.to_f
    Water::ReviewTransfer.new(payment: transfer_stop.water_payments.find_by!(method: "transfer"), reviewer: admin, decision: "confirmed").call
    Water::RecordPayment.new(customer: cash_customer, actor: admin, amount: 6000, method: "cash", source: "office").call
    visit driver_today_path
    open_driver_visit "Cliente efectivo"
    within "article" do
      assert_text "Saldo actual: Saldo a favor $1.000"
    end
    open_driver_visit "Cliente transferencia"
    within "article" do
      assert_text "Saldo actual: Cuenta al día"
      assert_no_text "Transferencias pendientes"
    end

    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    assert_text "Sin conexión"
    open_driver_visit "Cliente pendiente"
    within "article" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      find("[data-driver-pwa-target='waterCash']").set("5000")
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "3 de 3 resueltas"
    open_driver_visit "Cliente pendiente"
    within "article" do
      assert_text "Venta guardada en teléfono $5.000"
      assert_text "Saldo proyectado: Cuenta al día"
      assert_text "Sin confirmar"
    end
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: 500_000, uploadThroughput: 500_000)
  end
end
