require "application_system_test_case"

class DriverWaterProductsTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Productos PWA")
    @company = Company.create!(name: "Agua móvil", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600)
    @driver = @company.users.create!(name: "Chofer", email_address: "water-mobile-products@test.com", password: "password123", role: "driver")
    admin = @company.users.create!(name: "Admin", email_address: "water-mobile-products-admin@test.com", password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Cliente móvil", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @container_type = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    travel_to 1.day.ago do
      ContainerBalances::SetBalance.call(customer: @customer, type: @container_type, quantity: 2,
        actor: admin, reason: "Conteo inicial confirmado")
    end
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(customer: @customer, delivery_route: @route, scheduled_date: Date.current,
      water_planned_20l: 2, water_unit_price_20l: 800, water_unit_price_12l: 600)
    @soda = @company.products.create!(name: "Soda", price: 700)
    @customer.customer_products.create!(company: @company, product: @soda, usual_quantity: 1)
    page.driver.browser.manage.window.resize_to(390, 844)
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    click_button "Cliente móvil"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
  end

  test "detalle de agua prioriza datos y accesos de cierre" do
    within "dialog[open]" do
      click_button "Cancelar"
    end
    assert_text "Consumo habitual"
    assert_text "Deuda"
    assert_text "Envases en poder"
    assert_button "Registrar venta"
    assert_button "No necesitaba agua"
    assert_button "No atendió / Otro motivo"
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 840, deviceScaleFactor: 1, mobile: true)
    page.save_screenshot(Rails.root.join("tmp", "driver-water-detail-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
    click_button "No necesitaba agua"
    within "dialog[open]" do
      assert_equal "no_purchase", find('[data-driver-pwa-target="statusInput"]', visible: :all).value
    end
  end

  test "muestra productos previstos, controles y saldos sin ofrecer soda inhabilitada" do
    within "dialog[open]" do
      assert_text "Previstos: 2"
      assert_text "$800 por unidad"
      assert_text "20 L: 2 → 4"
      assert_no_text "12 L: 0"
      page.driver.browser.manage.window.resize_to(320, 720)
      assert page.evaluate_script("document.querySelector('dialog[open]').scrollWidth <= document.querySelector('dialog[open]').clientWidth")
      page.driver.browser.manage.window.resize_to(390, 844)
      assert_no_text "Soda"
      find("[aria-label='Disminuir entregados 20 L']").click
      assert_equal "1", find("[data-driver-pwa-target='waterDelivered20']").value
      assert_text "20 L: 2 → 3"
      find("[data-driver-pwa-target='waterReturned20']").set("1")
      assert_text "20 L: 2 → 2"
      find("[aria-label='Aumentar entregados 20 L']").click
      find("summary", text: "+ Agregar producto").click
      click_button "Bidón de agua de 12 L"
      assert_selector "[data-driver-pwa-target='waterDelivered12']", visible: true
      find("[data-driver-pwa-target='waterCash']").set("500")
      assert_text "Entrega actual: $1.600,00"
      assert_text "Pago recibido en efectivo: $500,00"
      page.save_screenshot(Rails.root.join("tmp", "driver-water-products-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 15
    assert_equal "delivered", @stop.reload.status
    assert_equal 500, @customer.water_payments.sole.amount
    assert_equal 1600, @customer.water_account_entries.find_by!(kind: "sale").amount
  end

  test "visita sin compra devuelve envases sin generar venta" do
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "No necesitaba agua").click
      find("[data-driver-pwa-target='waterDetails'] > summary").click
      find("[data-driver-pwa-target='waterReturned20']").set("1")
      assert_text "20 L: 2 → 1"
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 15
    assert_equal "no_purchase", @stop.reload.status
    assert_equal 1, @customer.customer_container_balances.find_by!(returnable_container_type: @container_type).quantity
    assert_empty @customer.water_account_entries.where(kind: "sale")
  end
  test "venta fiada y dos confirmaciones rápidas generan un solo cierre" do
    within "dialog[open]" do
      assert_text "Venta: $1.600,00"
      page.execute_script <<~JS
        const form = document.querySelector('dialog[open] form');
        form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
        form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
      JS
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 15
    assert_equal "delivered", @stop.reload.status
    assert_equal 1, @company.sync_operations.where(action: "close_stop", status: "applied").count
    assert_equal 1600, @customer.water_account_entries.find_by!(kind: "sale").amount
    assert_empty @customer.water_payments
  end
  test "conserva un cierre dinámico pendiente o rechazado sin reinterpretarlo" do
    within "dialog[open]" do
      click_button "Cancelar"
    end
    result = page.evaluate_async_script <<~JS, @stop.id
      const stopId = arguments[0], done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        const root = document.querySelector('[data-controller="driver-pwa"]');
        const controller = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa');
        const op = { operation_id: 'dynamic-pending-test', action_type: 'close_stop', created_at: Date.now(),
          payload: { stop_id: stopId, payload_version: 3, status: 'delivered', product_lines: [{ product_id: 42, delivered_quantity: 3, unit_price: '500' }], container_returns: [] } };
        await OfflineDB.enqueueClosure(op, [{ evidence_uuid: 'dynamic-evidence-test', operation_id: op.operation_id }]);
        const snapshot = JSON.parse(JSON.stringify(controller.snapshot));
        const stop = snapshot.routes.flatMap(route => route.stops).find(item => item.id === stopId);
        const before = { status: stop.status, account: stop.account_balance, delivered: stop.water_delivered_20l };
        await controller.mergePendingIntoSnapshot(snapshot);
        const after = { status: stop.status, account: stop.account_balance, delivered: stop.water_delivered_20l, pending: stop.pending_sync };
        await controller.loadRoutes(); // Proyectar también en pantalla el cierre todavía pendiente.
        await OfflineDB.rejectOperation(op, 'Revisar');
        await controller.loadRoutes(); // Revisar el rechazo con la visita actualizada desde el servidor.
        await controller.reviewRejectedClosure({ currentTarget: { dataset: { stopId: String(stopId) } } });
        const saved = (await OfflineDB.listOperations()).find(item => item.operation_id === op.operation_id);
        const evidence = (await OfflineDB.listEvidences()).find(item => item.evidence_uuid === 'dynamic-evidence-test');
        done({ before, after, payload: saved.payload, evidence: !!evidence, message: controller.errorMessageTarget.textContent });
      }).catch(error => done({ error: error.message }));
    JS
    assert_nil result["error"]
    assert_equal "delivered", result.dig("after", "status")
    assert_equal "1500.00", result.dig("after", "account")
    assert_equal result.dig("before", "delivered"), result.dig("after", "delivered")
    assert result["after"]["pending"]
    assert_equal 3, result.dig("payload", "product_lines", 0, "delivered_quantity")
    assert result["evidence"]
    assert_includes result["message"], "no puede editar"
  end
end
