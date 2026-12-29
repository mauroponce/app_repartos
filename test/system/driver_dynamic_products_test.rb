require "application_system_test_case"
require "net/http"

class DriverDynamicProductsTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Móvil dinámico")
    @company = Company.create!(name: "Agua dinámica", province_name: "Buenos Aires", business_type: "water_delivery",
      dynamic_delivery_enabled: true, water_price_20l: 1000, water_price_12l: 600)
    @driver = @company.users.create!(name: "Chofer", email_address: "dynamic-mobile@test.com", password: "password123", role: "driver")
    @admin = @company.users.create!(name: "Admin", email_address: "dynamic-mobile-admin@test.com", password: "password123", role: "admin")
    @customer = @company.customers.create!(name: "Cliente dinámico", street: "Mitre", locality: locality,
      water_account_opening_known: true)
    @water_type = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    travel_to 1.day.ago do
      ContainerBalances::SetBalance.call(customer: @customer, type: @water_type, quantity: 2,
        actor: @admin, reason: "Conteo inicial confirmado")
    end
    @type = @company.returnable_container_types.create!(name: "Sifón")
    @soda = @company.products.create!(name: "Soda", price: 700, returnable_container_type: @type)
    @pack = @company.products.create!(name: "Pack soda", price: 2400, sale_unit: "pack", returnable_container_type: @type, containers_per_unit: 6)
    @bottle = @company.products.create!(name: "Agua embotellada", price: 500, sale_unit: "pack")
    @customer.customer_products.create!(company: @company, product: @soda, usual_quantity: 1)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @stop = @company.stops.create!(customer: @customer, delivery_route: @route, scheduled_date: Date.current,
      water_planned_20l: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    StopProductLines::PrepareAdditional.call(@stop)
    page.driver.browser.manage.window.resize_to(390, 844)
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    click_button "Cliente dinámico"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
  end

  test "venta mixta con precios, envases compartidos y cobro parcial" do
    within "dialog[open]" do
      assert_text "Soda"
      assert_text "$700"
      find("summary", text: "+ Agregar producto").click
      fill_in "Buscar producto", with: "embotellada"
      assert_no_button "Pack soda"
      click_button "Agua embotellada"
      find("[aria-label='Aumentar Entregados Agua embotellada']").click
      find("summary", text: "+ Agregar producto").click
      click_button "Pack soda"
      find("[aria-label='Aumentar Entregados Pack soda']").click
      assert_no_selector "[data-dynamic-balance]"
      find("[aria-label='Aumentar Retirados Sifón']").click
      fill_in "Efectivo recibido ($)", with: "1000"
      assert_text "Venta: $5.600,00"
      assert page.evaluate_script("document.querySelector('dialog[open]').scrollWidth <= document.querySelector('dialog[open]').clientWidth")
      page.accept_confirm { find("[data-driver-pwa-target='closureSubmit']").click }
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 20
    assert_equal "delivered", @stop.reload.status
    assert_equal 5600, @customer.water_account_entries.find_by!(kind: "sale").amount
    assert_equal 1000, @customer.water_payments.sole.amount
    assert_equal [ 6, false ], @customer.customer_container_balances.find_by!(returnable_container_type: @type).attributes.values_at("quantity", "opening_known")
    assert_equal 1, @stop.stop_product_lines.find_by!(product: @pack).delivered_quantity
    assert_equal 1, @stop.stop_product_lines.find_by!(product: @bottle).delivered_quantity
    product_audit = StopProductLines::IntegrityAudit.call(company: @company)
    assert_includes product_audit.delete(:additional_sales), @stop.id
    product_audit.each_value { |entries| assert_empty entries }
  end

  test "cambia entre jornadas offline y sincroniza la entrega en su jornada original" do
    yesterday = Date.current - 1
    previous_customer = @company.customers.create!(name: "Cliente de ayer", street: "Paz", locality: @customer.locality)
    previous_route = @company.delivery_routes.create!(scheduled_date: yesterday, driver: @driver, status: "published")
    @company.stops.create!(customer: previous_customer, delivery_route: previous_route, scheduled_date: yesterday)
    within "dialog[open]" do
      click_button "Cancelar"
    end
    click_button "Volver"
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      navigator.serviceWorker.ready.then(() => {
        if (navigator.serviceWorker.controller) return done(true);
        navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true });
      });
    JS
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente de ayer"
    click_button "Hoy"
    assert_text "Cliente dinámico"
    cached = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done(!!(await OfflineDB.loadSnapshot('#{yesterday.iso8601}')) && !!(await OfflineDB.loadSnapshot('#{Date.current.iso8601}'))));
    JS
    assert cached
    click_button "Cliente dinámico"
    click_button "Registrar venta"
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    set_network(browser, offline: true)
    within "dialog[open]" do
      fill_in "Efectivo recibido ($)", with: "500"
      find("[aria-label='Aumentar Retirados Sifón']").click
      page.execute_script <<~JS
        const files = new DataTransfer();
        files.items.add(new File(['%PDF-1.4 evidencia'], 'evidencia.pdf', { type: 'application/pdf' }));
        document.querySelector('[data-driver-pwa-target=attachmentsInput]').files = files.files;
        const root = document.querySelector('[data-controller="signature-pad"]');
        const signature = window.Stimulus.getControllerForElementAndIdentifier(root, 'signature-pad');
        signature.ctx.beginPath(); signature.ctx.moveTo(10, 10); signature.ctx.lineTo(50, 35); signature.ctx.stroke(); signature.hasStrokes = true;
      JS
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Sin confirmar"
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente de ayer"
    assert_text "Sin confirmar"
    find('button[aria-label="Día siguiente"]').click
    check "Ver realizadas"
    click_button "Cliente dinámico"
    assert_text "Soda × 1"
    before = offline_journey_state
    assert_equal 1, before["operations"].length
    assert_equal 2, before["evidences"].length
    assert_equal "700.0", before["operations"].first.dig("payload", "product_lines").find { |line| line["product_id"] == @soda.id }["unit_price"]
    page.refresh
    assert_text "Sin confirmar"
    assert_equal before, offline_journey_state
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente de ayer"
    page.execute_script <<~JS
      window.originalFetchForJourneyTest = window.fetch;
      window.fetch = async (...args) => {
        if (args[1]?.method === 'POST' && String(args[0]).includes('/sincronizar')) {
          document.documentElement.dataset.syncWaiting = 'true';
          await new Promise(resolve => window.releaseJourneySync = resolve);
        }
        return window.originalFetchForJourneyTest(...args);
      };
    JS
    set_network(browser, offline: false)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_selector 'html[data-sync-waiting="true"]', visible: :all, wait: 20
    find('button[aria-label="Día siguiente"]').click
    assert_text "1 de"
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente de ayer"
    page.execute_script("window.releaseJourneySync()")
    assert_text "Al día", wait: 40
    assert_equal "delivered", @stop.reload.status
    assert_equal 2700, @stop.water_delivered_value
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    assert_equal 500, @stop.water_payments.sole.amount
    assert_equal [ 0, false ], @customer.customer_container_balances.find_by!(returnable_container_type: @type).attributes.values_at("quantity", "opening_known")
    assert_equal 2, @stop.stop_evidences.count
    saved = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done(await OfflineDB.loadSnapshot('#{Date.current.iso8601}')));
    JS
    saved_stop = saved.fetch("routes").flat_map { |route| route.fetch("stops") }.find { |stop| stop["id"] == @stop.id }
    assert_equal "delivered", saved_stop.fetch("status")
    assert_not saved_stop["pending_sync"]
    assert_empty offline_journey_state["operations"]
    assert_empty offline_journey_state["evidences"]
  ensure
    set_network(browser, offline: false) if browser
  end

  test "reapertura offline respeta cierre de sesión y cambio de empresa" do
    within "dialog[open]" do
      click_button "Cancelar"
    end
    click_button "Volver"
    assert_text "Cliente dinámico"
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      navigator.serviceWorker.ready.then(() => {
        if (navigator.serviceWorker.controller) return done(true);
        navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true });
      });
    JS
    find('button[title="Cerrar sesión"]').click
    assert_field "email_address"
    page.go_back
    assert_no_text "Cliente dinámico"
    visit login_path
    assert_field "email_address"
    state = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      Promise.all([navigator.serviceWorker.getRegistration(), caches.keys(), caches.match('/repartidor/offline')]).then(([registration, keys, shell]) =>
        done({ url: location.href, controlled: !!navigator.serviceWorker.controller, script: navigator.serviceWorker.controller?.scriptURL, active: !!registration?.active, keys, shell: !!shell }));
    JS
    assert state["controlled"], state.inspect
    assert state["shell"], state.inspect
    browser = page.driver.browser
    reopened = page.open_new_window
    page.switch_to_window(reopened)
    browser.execute_cdp("Network.enable")
    visit login_path
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      if (navigator.serviceWorker.controller) return done(true);
      navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true });
    JS
    set_network(browser, offline: true)
    reopen_cached_driver_shell
    assert_text "Conectate e ingresá para descargar tu reparto"
    assert_no_text "Cliente dinámico"
    set_network(browser, offline: false)
    same_company_driver = @company.users.create!(name: "Otro repartidor", email_address: "otro-chofer@test.com", password: "password123", role: "driver")
    visit login_path
    fill_in "email_address", with: same_company_driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "No tenés rutas publicadas para hoy", wait: 20
    set_network(browser, offline: true)
    reopen_cached_driver_shell
    assert_no_text "Cliente dinámico"
    set_network(browser, offline: false)
    find('button[title="Cerrar sesión"]').click
    assert_field "email_address"
    company = Company.create!(name: "Otra empresa", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    driver = company.users.create!(name: "Otro chofer", email_address: "otra-empresa@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente de otra empresa", street: "Mitre", locality: @customer.locality)
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    company.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current)
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "Cliente de otra empresa"
    set_network(browser, offline: true)
    reopen_cached_driver_shell
    assert_text "Cliente de otra empresa"
    assert_no_text "Cliente dinámico"
  ensure
    set_network(browser, offline: false) if browser
  end

  test "reapertura conserva payload histórico y evidencia pendiente" do
    within "dialog[open]" do
      click_button "Cancelar"
    end
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      navigator.serviceWorker.ready.then(() => {
        if (navigator.serviceWorker.controller) return done(true);
        navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true });
      });
    JS
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    set_network(browser, offline: true)
    operation_id = SecureRandom.uuid
    evidence_id = SecureRandom.uuid
    page.evaluate_async_script <<~JS, operation_id, evidence_id, @stop.id
      const [operationId, evidenceId, stopId] = arguments, done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.enqueueClosure({ operation_id: operationId, action_type: 'close_stop', created_at: Date.now(),
          payload: { payload_version: 2, stop_id: stopId, status: 'delivered', water_delivered_20l: 2 } },
          [{ evidence_uuid: evidenceId, operation_id: operationId, blob: new Blob(['archivo']) }]);
        done(true);
      });
    JS
    page.refresh
    assert_text "Sin confirmar"
    restored = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done({ operation: (await OfflineDB.listOperations())[0],
        evidence: (await OfflineDB.listEvidences())[0] && { id: (await OfflineDB.listEvidences())[0].evidence_uuid,
          size: (await OfflineDB.listEvidences())[0].blob.size } }));
    JS
    assert_equal operation_id, restored.dig("operation", "operation_id")
    assert_equal 2, restored.dig("operation", "payload", "payload_version")
    assert_equal 2, restored.dig("operation", "payload", "water_delivered_20l")
    assert_equal({ "id" => evidence_id, "size" => 7 }, restored["evidence"])
  ensure
    set_network(browser, offline: false) if browser
  end
  test "entrega parcial conserva soda pendiente en el reintento" do
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "Entrega parcial").click
      find("[aria-label='Disminuir Entregados Soda']").click
      find("[aria-label='Aumentar Pendientes Soda']").click
      find("[data-driver-pwa-target='rescheduleBox'] .rh-cdate-trigger").click
      find(".rh-dp-day[aria-label='#{(Date.current + 1).strftime('%d/%m/%Y')}']").click
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 20
    assert_equal "partially_delivered", @stop.reload.status
    retry_stop = @company.stops.find_by!(scheduled_date: Date.current + 1)
    assert_equal 1, retry_stop.stop_product_lines.find_by!(product: @soda).planned_quantity
    assert_equal 2000, @customer.water_account_entries.find_by!(kind: "sale").amount
  end

  test "sin compra devuelve envases sin vender productos" do
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "No necesitaba agua").click
      find("[data-driver-pwa-target='waterDetails'] > summary").click
      find("[aria-label='Aumentar Retirados Sifón']").click
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 20
    assert_equal "no_purchase", @stop.reload.status
    assert_equal [ -1, false ], @customer.customer_container_balances.find_by!(returnable_container_type: @type).attributes.values_at("quantity", "opening_known")
    assert_empty @stop.water_account_entries
  end

  test "transferencia queda pendiente sin reducir la deuda confirmada" do
    within "dialog[open]" do
      fill_in "Transferencia declarada ($)", with: "500"
      assert_text "Transferencias a revisar: $500,00"
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 20
    assert_equal "pending", @customer.water_payments.sole.status
    assert_equal 2700, @customer.water_account_balance
  end

  test "reprogramación conserva los productos previstos sin generar venta" do
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "Reprogramar").click
      find("[data-driver-pwa-target='rescheduleBox'] .rh-cdate-trigger").click
      find(".rh-dp-day[aria-label='#{(Date.current + 1).strftime('%d/%m/%Y')}']").click
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Al día", wait: 20
    assert_equal "rescheduled", @stop.reload.status
    retry_stop = @company.stops.find_by!(scheduled_date: Date.current + 1)
    assert_equal 1, retry_stop.stop_product_lines.find_by!(product: @soda).planned_quantity
    assert_empty @stop.water_account_entries
  end

  test "jornada offline conserva ventas cobros envases reintento y evidencia tras reautenticación" do
    locality = @customer.locality
    partial_customer = @company.customers.create!(name: "Cliente parcial", street: "Belgrano", locality: locality,
      water_account_opening_known: true)
    partial_customer.customer_products.create!(company: @company, product: @soda, usual_quantity: 2)
    partial_stop = @company.stops.create!(customer: partial_customer, delivery_route: @route, scheduled_date: Date.current,
      water_planned_20l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    StopProductLines::PrepareAdditional.call(partial_stop)
    debtor = @company.customers.create!(name: "Cliente deudor", street: "San Martín", locality: locality,
      water_account_opening_known: true)
    travel_to 1.day.ago do
      ContainerBalances::SetBalance.call(customer: debtor, type: @water_type, quantity: 2,
        actor: @admin, reason: "Conteo inicial confirmado")
    end
    debtor.water_account_entries.create!(company: @company, kind: "opening", amount: 1000, actor: @admin)
    debtor_stop = @company.stops.create!(customer: debtor, delivery_route: @route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    credit = @company.customers.create!(name: "Cliente saldo a favor", street: "Rivadavia", locality: locality,
      water_account_opening_known: true)
    credit.water_account_entries.create!(company: @company, kind: "opening", amount: -1200, actor: @admin)
    credit_stop = @company.stops.create!(customer: credit, delivery_route: @route, scheduled_date: Date.current,
      water_planned_20l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    unplanned = @company.customers.create!(name: "Cliente sin consumo", street: "Sarmiento", locality: locality,
      water_account_opening_known: true)
    unplanned_stop = @company.stops.create!(customer: unplanned, delivery_route: @route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    rescheduled_customer = @company.customers.create!(name: "Cliente reprogramado", street: "Caseros", locality: locality,
      water_balance_12l_known: true, water_account_opening_known: true)
    rescheduled_stop = @company.stops.create!(customer: rescheduled_customer, delivery_route: @route, scheduled_date: Date.current,
      water_planned_12l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    other_driver = @company.users.create!(name: "Segundo", email_address: "dynamic-mobile-second@test.com", password: "password123", role: "driver")
    other_route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: other_driver, status: "published")
    unknown = @company.customers.create!(name: "Cliente saldo desconocido", street: "Perú", locality: locality, water_account_opening_known: true)
    unknown_stop = @company.stops.create!(customer: unknown, delivery_route: other_route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    within "dialog[open]" do
      click_button "Cancelar"
    end
    page.refresh
    assert_text "Cliente deudor"
    browser = page.driver.browser
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      navigator.serviceWorker.ready.then(() => {
        if (navigator.serviceWorker.controller) return done(true);
        navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true });
      });
    JS
    browser.execute_cdp("Network.enable")
    set_network(browser, offline: true)
    show_stop "Cliente dinámico"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      find("summary", text: "+ Agregar producto").click
      click_button "Agua embotellada"
      find("[aria-label='Aumentar Entregados Agua embotellada']").click
      fill_in "Efectivo recibido ($)", with: "500"
      page.execute_script <<~JS
        const files = new DataTransfer();
        files.items.add(new File(['%PDF-1.4 jornada'], 'jornada.pdf', { type: 'application/pdf' }));
        document.querySelector('[data-driver-pwa-target=attachmentsInput]').files = files.files;
      JS
      page.accept_confirm { find("[data-driver-pwa-target='closureSubmit']").click }
    end
    assert_no_selector "dialog[open]"
    page.refresh
    assert_text "Cliente parcial"
    assert_text "Sin confirmar"
    show_stop "Cliente parcial"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "Entrega parcial").click
      find("[aria-label='Disminuir Entregados Soda']").click
      find("[aria-label='Aumentar Pendientes Soda']").click
      find("[data-driver-pwa-target='rescheduleBox'] .rh-cdate-trigger").click
      find(".rh-dp-day[aria-label='#{(Date.current + 1).strftime('%d/%m/%Y')}']").click
      fill_in "Transferencia declarada ($)", with: "250"
      page.execute_script <<~JS
        const files = new DataTransfer();
        files.items.add(new File(['%PDF-1.4 parcial'], 'parcial.pdf', { type: 'application/pdf' }));
        document.querySelector('[data-driver-pwa-target=attachmentsInput]').files = files.files;
      JS
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    previous_window = page.current_window
    reopened = page.open_new_window
    browser.switch_to.window(previous_window.handle)
    browser.close
    page.switch_to_window(reopened)
    browser.execute_cdp("Network.enable")
    set_network(browser, offline: true)
    visit driver_today_path
    assert_text "Cliente deudor"
    assert_text "Sin confirmar"
    restored = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done({ operations: (await OfflineDB.listOperations()).length,
        evidences: (await OfflineDB.listEvidences()).length }));
    JS
    assert_equal 2, restored["operations"]
    assert_equal 2, restored["evidences"]
    show_stop "Cliente deudor"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "No necesitaba agua").click
      water_type = @company.returnable_container_types.find_by!(historical_key: "water_20l")
      type_name = water_type.name
      find("[data-driver-pwa-target='waterDetails'] > summary").click
      find("summary", text: "Envases vacíos retirados").click
      find("[aria-label='Aumentar Retirados #{type_name}']").click
      find("[data-driver-pwa-target='paymentDetails'] > summary").click
      fill_in "Efectivo recibido ($)", with: "100"
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    show_stop "Cliente saldo a favor"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      assert_text "Saldo a favor anterior"
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    show_stop "Cliente sin consumo"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      find("summary", text: "+ Agregar producto").click
      click_button "Pack soda"
      find("[aria-label='Aumentar Entregados Pack soda']").click
      find("[aria-label='Aumentar Retirados Sifón']").click
      page.accept_confirm { find("[data-driver-pwa-target='closureSubmit']").click }
    end
    assert_no_selector "dialog[open]"
    show_stop "Cliente reprogramado"
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
    within "dialog[open]" do
      find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "Reprogramar").click
      find("[data-driver-pwa-target='rescheduleBox'] .rh-cdate-trigger").click
      find(".rh-dp-day[aria-label='#{(Date.current + 1).strftime('%d/%m/%Y')}']").click
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Sin confirmar"
    queued = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done(await OfflineDB.listOperations()));
    JS
    assert_equal 6, queued.length
    @bottle.update!(name: "Botella renombrada", price: 999)
    @driver.sessions.delete_all
    set_network(browser, offline: false)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "La sesión venció", wait: 20
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "6 de", wait: 30
    assert_no_text "Sin confirmar", wait: 30
    assert_text "Al día", wait: 30
    assert_equal [ "delivered", "partially_delivered", "no_purchase" ], [ @stop.reload.status, partial_stop.reload.status, debtor_stop.reload.status ]
    assert_equal 3200, @stop.water_delivered_value
    assert_equal 2700, @customer.water_account_balance
    assert_equal 500, @stop.water_payments.sole.amount
    assert_equal [ 1, false ], @customer.customer_container_balances.find_by!(returnable_container_type: @type).attributes.values_at("quantity", "opening_known")
    assert_equal 4, @customer.customer_container_balances.find_by!(returnable_container_type: @water_type).quantity
    assert_equal 500, @stop.stop_product_lines.find_by!(product: @bottle).unit_price
    assert_equal 1700, partial_stop.water_delivered_value
    assert_equal 1, partial_stop.stop_product_lines.find_by!(product: @soda).pending_quantity
    retry_stop = @company.stops.find_by!(customer: partial_customer, scheduled_date: Date.current + 1)
    assert_equal 1, retry_stop.stop_product_lines.find_by!(product: @soda).planned_quantity
    assert_equal "pending", partial_stop.water_payments.sole.status
    assert_equal 250, partial_stop.water_payments.sole.amount
    assert_equal 1700, partial_customer.water_account_balance
    assert_equal 900, debtor.water_account_balance
    assert_equal 1, debtor.customer_container_balances.find_by!(returnable_container_type: @water_type).quantity
    assert_equal 1, @stop.stop_evidences.count
    assert_equal 1, partial_stop.stop_evidences.count
    assert_equal "completed", @route.reload.status
    assert_equal "delivered", credit_stop.reload.status
    assert_equal(-200, credit.water_account_balance)
    assert_equal "delivered", unplanned_stop.reload.status
    assert_equal 2400, unplanned_stop.water_delivered_value
    assert_equal [ 5, false ], unplanned.customer_container_balances.find_by!(returnable_container_type: @type).attributes.values_at("quantity", "opening_known")
    assert_equal "rescheduled", rescheduled_stop.reload.status
    assert_equal 1, @company.stops.find_by!(customer: rescheduled_customer, scheduled_date: Date.current + 1).water_planned_12l
    assert_equal 6, @company.sync_operations.where(action: "close_stop", status: "applied").count
    queued.each do |operation|
      assert_equal operation["payload"], @company.sync_operations.find_by!(operation_id: operation["operation_id"]).payload
    end
    assert_equal 2, @company.incidents.where(stop_id: [ partial_stop.id, rescheduled_stop.id ]).count
    first_recorded = queued.find { |operation| operation.dig("payload", "stop_id") == @stop.id }
    replay = page.evaluate_async_script <<~JS, first_recorded
      const done = arguments[arguments.length - 1], operation = arguments[0];
      const root = document.querySelector('[data-controller="driver-pwa"]');
      fetch(root.dataset.driverPwaSyncUrlValue, { method: 'POST', headers: { 'Content-Type': 'application/json',
        'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]')?.content || '', Accept: 'application/json' },
        body: JSON.stringify(operation) }).then(response => response.json()).then(done).catch(error => done({ error: error.message }));
    JS
    assert replay["idempotent_replay"]
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    Capybara.using_session(:segundo_repartidor_4c) do
      visit login_path
      fill_in "email_address", with: other_driver.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      show_stop "Cliente saldo desconocido"
      within ".driver-detail-sheet" do
        click_button "Registrar venta"
      end
      within "dialog[open]" do
        find("summary", text: "Envases vacíos retirados").click
        assert_text "Cantidad inicial desconocida · cambio registrado: +0"
        assert_no_text "Registrados: 0"
        find("[data-driver-pwa-target='statusInput']", visible: :all).sibling(".rh-cselect-trigger").click
        find(".rh-cselect-option", text: "No necesitaba agua").click
        find("[data-driver-pwa-target='closureSubmit']").click
      end
      assert_no_selector "dialog[open]"
      assert_no_text "Sin confirmar", wait: 30
      assert_equal "no_purchase", unknown_stop.reload.status
      assert_equal "completed", other_route.reload.status
      assert_empty unknown_stop.water_container_movements
    end
    original = queued.find { |operation| operation.dig("payload", "stop_id") == @stop.id }
    duplicate_id = SecureRandom.uuid
    counts = [ @stop.water_account_entries.count, @stop.water_payments.count, @stop.water_container_movements.count ]
    Capybara.using_session(:dispositivo_duplicado_4c) do
      visit login_path
      fill_in "email_address", with: @driver.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_text "Al día"
      saved = page.evaluate_async_script <<~JS, duplicate_id, original["payload"]
        const done = arguments[arguments.length - 1];
        const [operationId, payload] = arguments;
        import('lib/offline_db').then(async ({ OfflineDB, generateUuid }) => {
          const evidence = { evidence_uuid: generateUuid(), operation_id: operationId, stop_id: payload.stop_id,
            kind: 'attachment', filename: 'duplicado.pdf', blob: new Blob(['%PDF-1.4 duplicado'], { type: 'application/pdf' }), created_at: Date.now() };
          await OfflineDB.enqueueClosure({ operation_id: operationId, action_type: 'close_stop', payload, created_at: Date.now() }, [evidence]);
          window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa').syncNow();
          done('ok');
        }).catch((error) => done(error.message));
      JS
      assert_equal "ok", saved
      assert_text "Atención", wait: 30
      status = page.evaluate_async_script <<~JS, duplicate_id
        const done = arguments[arguments.length - 1], id = arguments[0];
        import('lib/offline_db').then(async ({ OfflineDB }) => {
          for (let i = 0; i < 200; i++) {
            const op = (await OfflineDB.listOperations()).find(item => item.operation_id === id);
            if (op?.sync_state === 'rejected' && !(await OfflineDB.listEvidences()).some(item => item.operation_id === id)) return done('ok');
            await new Promise(resolve => setTimeout(resolve, 100));
          }
          done('timeout');
        });
      JS
      assert_equal "ok", status
    end
    duplicate = @company.sync_operations.find_by!(operation_id: duplicate_id)
    assert_equal "conflict", duplicate.status
    assert_equal original["payload"], duplicate.payload
    assert_equal 1, duplicate.sync_operation_evidences.count
    Capybara.using_session(:administracion_4c) do
      visit login_path
      fill_in "email_address", with: @admin.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_current_path admin_planning_path, wait: 20
      visit admin_sync_operation_path(duplicate)
      assert_text "Productos y envases declarados"
      assert_text "Agua embotellada"
      fill_in "Motivo de la conciliación", with: "Es la misma visita"
      click_button "Confirmar conciliación"
      assert_text "Conciliado por", wait: 20
    end
    assert duplicate.reload.resolved_at?
    assert_equal counts, [ @stop.water_account_entries.count, @stop.water_payments.count, @stop.water_container_movements.count ]
    Capybara.using_session(:dispositivo_duplicado_4c) do
      page.execute_script("window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller=driver-pwa]'), 'driver-pwa').syncNow()")
      assert_text "Al día", wait: 30
      remaining = page.evaluate_async_script <<~JS, duplicate_id
        const done = arguments[arguments.length - 1], id = arguments[0];
        import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listOperations()).some(item => item.operation_id === id)));
      JS
      assert_not remaining
    end
    product_audit = StopProductLines::IntegrityAudit.call(company: @company)
    assert_includes product_audit.delete(:additional_sales), @stop.id
    product_audit.each_value { |entries| assert_empty entries }
  ensure
    set_network(browser, offline: false) if browser
  end

  test "una actualización de la hoja no sustituye la versión del formulario abierto" do
    version = @stop.water_visit_version
    @stop.update!(water_planned_20l: 3)
    refreshed = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const controller = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa');
      controller.loadRoutes().then(() => done('ok')).catch((error) => done(error.message));
    JS
    assert_equal "ok", refreshed
    within "dialog[open]" do
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Atención", wait: 30
    operation = @company.sync_operations.find_by!(action: "close_stop")
    assert_equal "conflict", operation.status
    assert_equal version, operation.payload["water_visit_version"]
    assert_equal "pending", @stop.reload.status
    assert_empty @stop.water_account_entries
  end

  test "dos visitas offline del mismo cliente mantienen saldo proyectado y sincronizan" do
    second = @company.stops.create!(customer: @customer, delivery_route: @route, scheduled_date: Date.current,
      water_planned_20l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    within "dialog[open]" do
      click_button "Cancelar"
    end
    page.refresh
    assert_selector 'button[data-action="driver-pwa#selectStop"]', text: "Cliente dinámico", count: 2
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    open_dynamic_stop(@stop.id)
    within "dialog[open]" do
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    check "Ver realizadas"
    open_driver_visit "Cliente dinámico"
    assert_text "Saldo proyectado"
    open_dynamic_stop(second.id)
    within "dialog[open]" do
      assert_text "Deuda anterior proyectada"
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 30
    assert_equal "delivered", @stop.reload.status
    assert_equal "delivered", second.reload.status
    assert_equal 3700, @customer.water_account_balance
    assert_equal 2, @customer.water_account_entries.where(kind: "sale").count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "actualizar service worker conserva la operación pendiente" do
    skip "Service worker requiere origen seguro" unless page.evaluate_script("'serviceWorker' in navigator")
    ready = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      Promise.race([navigator.serviceWorker.ready.then(() => 'ready'), new Promise((resolve) => setTimeout(() => resolve('timeout'), 10000))]).then(done);
    JS
    assert_equal "ready", ready
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    within "dialog[open]" do
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    browser.execute_cdp("Network.setBlockedURLs", urls: [ "*sincronizar*" ])
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    result = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      (async () => {
        const { OfflineDB } = await import('lib/offline_db');
        const before = await OfflineDB.listOperations();
        await navigator.serviceWorker.ready;
        const reg = await navigator.serviceWorker.register('/service-worker?revision=4c-test', { scope: '/' });
        const worker = reg.installing || reg.waiting || reg.active;
        if (!['installed', 'activated'].includes(worker.state)) await new Promise((resolve) => worker.addEventListener('statechange', () => { if (['installed', 'activated'].includes(worker.state)) resolve(); }));
        const after = await OfflineDB.listOperations();
        done({ before: JSON.stringify(before), after: JSON.stringify(after), script: worker.scriptURL, state: worker.state });
      })().catch((error) => done({ error: error.message }));
    JS
    assert_nil result["error"]
    assert_includes result["script"], "revision=4c-test"
    assert_equal result["before"], result["after"]
    assert_includes result["after"], '"payload_version":3'
    browser.execute_cdp("Network.setBlockedURLs", urls: [])
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 30
    assert_equal "delivered", @stop.reload.status
  ensure
    browser&.execute_cdp("Network.setBlockedURLs", urls: [])
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "respuesta perdida después del cierre se reintenta sin duplicar movimientos" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    within "dialog[open]" do
      fill_in "Efectivo recibido ($)", with: "500"
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    page.execute_script <<~JS
      window.__lostClosureResponse = 0;
      const originalFetch = window.fetch.bind(window);
      window.fetch = async (...args) => {
        const response = await originalFetch(...args);
        if (!window.__lostClosureResponse && String(args[0]).includes('/sincronizar') && args[1]?.method === 'POST') {
          window.__lostClosureResponse = 1;
          throw new TypeError('Respuesta perdida después de enviar');
        }
        return response;
      };
    JS
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 30
    assert_no_text "Error de red al sincronizar", wait: 20
    assert_equal 1, page.evaluate_script("window.__lostClosureResponse")
    assert_equal 1, @company.sync_operations.where(action: "close_stop", status: "applied").count
    assert_equal 1, @stop.water_account_entries.where(kind: "sale").count
    assert_equal 1, @stop.water_payments.count
    assert_equal [ 1, 2 ], @stop.water_container_movements.pluck(:delta).sort
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "sesión vencida entre verificación y envío no elimina la operación" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    within "dialog[open]" do
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    page.execute_script <<~JS
      const originalFetch = window.fetch.bind(window);
      window.fetch = async (...args) => {
        if (String(args[0]).includes('/sincronizar') && args[1]?.method === 'POST') {
          document.documentElement.dataset.syncPaused = 'true';
          await new Promise((resolve) => { window.resumeClosureRequest = resolve; });
        }
        return originalFetch(...args);
      };
    JS
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_selector "html[data-sync-paused='true']", visible: :all, wait: 20
    @driver.sessions.delete_all
    page.execute_script("window.resumeClosureRequest()")
    assert_text "La sesión venció", wait: 20
    pending = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listOperations()).length));
    JS
    assert_equal 1, pending
    assert_equal "pending", @stop.reload.status
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    check "Ver realizadas", wait: 30
    click_button "Cliente dinámico"
    assert_text "Cierre registrado", wait: 30
    assert_no_text "Sin confirmar", wait: 30
    assert_text "Al día", wait: 30
    assert_equal 1, @company.sync_operations.where(action: "close_stop", status: "applied").count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "sesión vencida conserva cierre y evidencia hasta reingresar" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    within "dialog[open]" do
      page.execute_script <<~JS
        const files = new DataTransfer();
        files.items.add(new File(['%PDF-1.4 prueba'], 'evidencia.pdf', { type: 'application/pdf' }));
        document.querySelector('[data-driver-pwa-target=attachmentsInput]').files = files.files;
      JS
      find("[data-driver-pwa-target='closureSubmit']").click
    end
    assert_no_selector "dialog[open]"
    assert_text "Sin confirmar"
    @driver.sessions.delete_all
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "La sesión venció", wait: 20
    assert_equal "pending", @stop.reload.status
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    check "Ver realizadas", wait: 30
    click_button "Cliente dinámico"
    assert_text "Cierre registrado", wait: 30
    assert_no_text "Sin confirmar", wait: 30
    assert_text "Al día", wait: 30
    assert_equal "delivered", @stop.reload.status
    assert_equal 1, @stop.stop_evidences.count
    assert_equal 1, @company.sync_operations.where(action: "close_stop", status: "applied").count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "cierre sin conexión conserva productos y sincroniza una sola vez" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    within "dialog[open]" do
      find("summary", text: "+ Agregar producto").click
      click_button "Agua embotellada"
      find("[aria-label='Aumentar Entregados Agua embotellada']").click
      page.accept_confirm do
        page.execute_script <<~JS
          const form = document.querySelector('dialog[open] form');
          form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
          form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
        JS
      end
    end
    assert_no_selector "dialog[open]"
    check "Ver realizadas"
    open_driver_visit "Cliente dinámico"
    assert_text "Sin confirmar"
    assert_text "Agua embotellada × 1"
    browser.execute_cdp("Network.setBlockedURLs", urls: [ "*sincronizar*" ])
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.refresh
    assert_text "Sin confirmar"
    check "Ver realizadas"
    click_button "Cliente dinámico"
    assert_text "Agua embotellada × 1"
    assert_equal "pending", @stop.reload.status
    browser.execute_cdp("Network.setBlockedURLs", urls: [])
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 20
    assert_equal "delivered", @stop.reload.status
    assert_equal 3200, @customer.water_account_entries.find_by!(kind: "sale").amount
    assert_equal 1, @company.sync_operations.where(action: "close_stop", status: "applied").count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end
  private

  def offline_journey_state
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done({ operations: await OfflineDB.listOperations(),
        evidences: (await OfflineDB.listEvidences()).map((e) => ({ id: e.evidence_uuid, operation_id: e.operation_id, kind: e.kind, size: e.blob.size })) }));
    JS
  end

  def show_stop(name)
    return if has_selector?("article", text: name, wait: 0)
    click_button "Volver" if has_button?("Volver", wait: 0)
    click_button name
  end

  def open_dynamic_stop(stop_id)
    click_button "Volver" if has_button?("Volver", wait: 0)
    find(%(button[data-action="driver-pwa#selectStop"][data-stop-id="#{stop_id}"])).click
    within ".driver-detail-sheet" do
      click_button "Registrar venta"
    end
  end
  private

  def reopen_cached_driver_shell
    shell = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      caches.match('/repartidor/offline').then(async response => done(response && await response.text()));
    JS
    assert shell.present?
    page.execute_script("document.open(); document.write(arguments[0]); document.close()", shell)
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      Promise.all([import('@hotwired/stimulus'), import('@hotwired/stimulus-loading')]).then(([stimulus, loading]) => {
        window.Stimulus?.stop();
        window.Stimulus = stimulus.Application.start();
        loading.eagerLoadControllersFrom('controllers', window.Stimulus);
        done(true);
      });
    JS
  end

  def set_network(browser, offline:, browser_offline: offline)
    if ENV["PWA_NETWORK_GATE_URL"].present?
      response = Net::HTTP.get_response(URI("#{ENV.fetch('PWA_NETWORK_GATE_URL')}/#{offline ? 'offline' : 'online'}"))
      raise "No se pudo cambiar la red de prueba" unless response.is_a?(Net::HTTPSuccess)
    end
    browser.execute_cdp("Network.emulateNetworkConditions", offline: browser_offline, latency: 0,
      downloadThroughput: browser_offline ? 0 : -1, uploadThroughput: browser_offline ? 0 : -1)
  end
end
