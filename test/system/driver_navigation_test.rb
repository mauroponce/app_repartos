require "application_system_test_case"

class DriverNavigationTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Navegación")
    company = Company.create!(name: "Repartos", province_name: "Buenos Aires")
    driver = company.users.create!(name: "Ana Repartidora", email_address: "navigation-driver@test.com", password: "password123", role: "driver")
    first = company.customers.create!(name: "Cliente pendiente", street: "Mitre", locality: locality, latitude: -34.6, longitude: -58.4)
    second = company.customers.create!(name: "Cliente atendido", street: "Belgrano", locality: locality, latitude: -34.61, longitude: -58.41)
    unlocated = company.customers.create!(name: "Cliente sin ubicación", street: "Sarmiento", locality: locality)
    @route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published", departure_time: "09:00")
    company.stops.create!(customer: first, delivery_route: @route, scheduled_date: Date.current, position: 1)
    company.stops.create!(customer: second, delivery_route: @route, scheduled_date: Date.current, position: 2).update_columns(status: "delivered")
    company.stops.create!(customer: unlocated, delivery_route: @route, scheduled_date: Date.current, position: 3)
    route2 = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published", departure_time: "10:00")
    company.stops.create!(customer: first, delivery_route: route2, scheduled_date: Date.current)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 840, deviceScaleFactor: 1, mobile: true)
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "Cliente pendiente"
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const wait = () => {
        const root = document.querySelector('[data-controller="driver-pwa"]');
        const controller = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa');
        if (controller && !controller.syncing) done(true); else setTimeout(wait, 50);
      };
      wait();
    JS
    page.save_screenshot(Rails.root.join("tmp", "driver-navigation-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
  end

  test "navega entre secciones y filtra las paradas de cada vuelta" do
    assert_button "Pendientes 2"
    assert_no_text "Cliente atendido"
    click_button "Con resultado 1"
    assert_text "Cliente atendido"
    assert_no_text "Cliente pendiente"
    click_button "Todas 3"
    assert_text "Cliente sin ubicación"
    click_button "Cliente pendiente"
    assert_button "Cerrar parada"
    page.save_screenshot(Rails.root.join("tmp", "driver-stop-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
    click_button "Volver"
    find('select[aria-label="Seleccionar vuelta"]').select "Vuelta 2"
    assert_button "Todas 1"
    click_button "Mi ruta"
    assert_text "Próxima parada"
    click_button "Incidencias"
    assert_text "No tenés incidencias"
    click_button "Paradas"
    assert_selector 'button[data-section="stops"][aria-pressed="true"]'
    assert_equal "Vuelta 2", find('select[aria-label="Seleccionar vuelta"] option:checked').text
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
  end

  test "consulta otra fecha, conserva la sección y deshabilita cierres futuros" do
    tomorrow = Date.current + 1
    route = @route.company.delivery_routes.create!(scheduled_date: tomorrow, driver: @route.driver, status: "published")
    @route.company.stops.create!(customer: @route.stops.first.customer, delivery_route: route, scheduled_date: tomorrow)
    click_button "Mi ruta"
    assert_selector 'button[data-section="route"][aria-pressed="true"]'
    find('button[aria-label="Día siguiente"]').click
    assert_text "Solo consulta"
    assert_button "Solo consulta", disabled: true
    assert_no_button "Iniciar ruta"
    assert_selector 'button[data-section="route"][aria-pressed="true"]'
    find('button[aria-label="Día siguiente"]').click
    assert_text "No tenés rutas publicadas para esta fecha"
    click_button "Hoy"
    assert_text "Próxima parada"
    assert_button "Cerrar parada"
  end

  test "permite consultar resultados de una fecha anterior" do
    yesterday = Date.current - 1
    route = @route.company.delivery_routes.create!(scheduled_date: yesterday, driver: @route.driver, status: "completed")
    stop = @route.company.stops.create!(customer: @route.stops.first.customer, delivery_route: route, scheduled_date: yesterday)
    stop.update_columns(status: "delivered")
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente pendiente"
    click_button "Cliente pendiente"
    assert_button "Cierre registrado", disabled: true
    assert_no_button "Iniciar ruta"
  end

  test "selecciona una fecha desde el calendario" do
    date = (Date.current + 3).iso8601
    assert_equal "auto", page.evaluate_script("getComputedStyle(document.querySelector('[data-driver-pwa-target=dateInput]')).pointerEvents")
    page.execute_script <<~JS, date
      const input = document.querySelector('[data-driver-pwa-target="dateInput"]');
      input.value = arguments[0];
      input.dispatchEvent(new Event('change', { bubbles: true }));
    JS
    assert_selector "[data-driver-pwa-date-value='#{date}']"
    assert_text "No tenés rutas publicadas para esta fecha"
  end

  test "descarta la respuesta tardía de una fecha anterior" do
    tomorrow = Date.current + 1
    route = @route.company.delivery_routes.create!(scheduled_date: tomorrow, driver: @route.driver, status: "published")
    @route.company.stops.create!(customer: @route.stops.first.customer, delivery_route: route, scheduled_date: tomorrow)
    page.execute_script <<~JS
      const original = window.fetch.bind(window);
      window.fetch = async (...args) => {
        const first = String(args[0]).includes('date=#{(Date.current + 1).iso8601}');
        if (first) {
          document.documentElement.dataset.firstDateRequested = 'true';
          await new Promise((resolve) => { window.releaseFirstDate = resolve; });
        }
        const response = await original(...args);
        if (first) setTimeout(() => { document.documentElement.dataset.firstDateResponded = 'true'; }, 0);
        return response;
      };
    JS
    find('button[aria-label="Día siguiente"]').click
    assert_selector "[data-driver-pwa-date-value='#{(Date.current + 1).iso8601}']"
    assert_selector "html[data-first-date-requested='true']", visible: :all
    find('button[aria-label="Día siguiente"]').click
    assert_text "No tenés rutas publicadas para esta fecha"
    page.execute_script("window.releaseFirstDate()")
    assert_selector "html[data-first-date-responded='true']", visible: :all
    assert_selector "[data-driver-pwa-date-value='#{(Date.current + 2).iso8601}']"
    assert_text "No tenés rutas publicadas para esta fecha"
    assert_no_text "Cliente pendiente"
  end

  test "consulta jornadas offline y conserva la cola al cambiar de fecha" do
    find('button[aria-label="Día anterior"]').click
    assert_text "No tenés rutas publicadas para esta fecha"
    click_button "Hoy"
    assert_text "Cliente pendiente"
    browser = page.driver.browser
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    page.execute_script("window.dispatchEvent(new Event('offline'))")
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.enqueueOperation({ operation_id: 'date-pending-test', date: '#{Date.current.iso8601}', action_type: 'start_route', payload: { delivery_route_id: #{@route.id} } });
        const root = document.querySelector('[data-controller="driver-pwa"]');
        await window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa').updatePendingBadge();
        done(true);
      });
    JS
    find('button[aria-label="Día anterior"]').click
    assert_text "No tenés rutas publicadas para esta fecha"
    assert_text "Sin confirmar (1)"
    find('button[aria-label="Día siguiente"]').click
    assert_text "Cliente pendiente"
    find('button[aria-label="Día siguiente"]').click
    assert_text "No hay datos guardados para esta fecha"
    assert_text "Sin confirmar (1)"
    count = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listOperations()).length));
    JS
    assert_equal 1, count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "una hoja anterior sin fecha operativa no habilita cierres sin conexión" do
    browser = page.driver.browser
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        const root = document.querySelector('[data-controller="driver-pwa"]');
        const controller = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa');
        const snapshot = await OfflineDB.loadSnapshot(controller.dateValue);
        delete snapshot.operational_date;
        await OfflineDB.saveSnapshot(controller.dateValue, snapshot);
        root.dataset.offlineShell = 'true';
        controller.operationalDateValue = '';
        await controller.loadRoutes();
        done(true);
      });
    JS
    assert_text "Conectate para validar la fecha"
    click_button "Cliente pendiente"
    assert_button "Solo consulta", disabled: true
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "reabre reparto general offline y sincroniza cierres de dos jornadas" do
    yesterday = Date.current - 1
    previous_route = @route.company.delivery_routes.create!(scheduled_date: yesterday, driver: @route.driver, status: "published")
    previous_stop = @route.company.stops.create!(customer: @route.stops.first.customer, delivery_route: previous_route, scheduled_date: yesterday)
    today_stop = @route.stops.find_by!(customer: previous_stop.customer)
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      navigator.serviceWorker.ready.then(() => navigator.serviceWorker.controller ? done(true) :
        navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true }));
    JS
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente pendiente"
    click_button "Hoy"
    assert_text "Cliente pendiente"
    browser = page.driver.browser
    if ENV["PWA_NETWORK_GATE_URL"].present?
      Net::HTTP.get_response(URI("#{ENV.fetch('PWA_NETWORK_GATE_URL')}/offline"))
    end
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        for (const [date, stop] of [['#{yesterday.iso8601}', #{previous_stop.id}], ['#{Date.current.iso8601}', #{today_stop.id}]]) {
          await OfflineDB.enqueueOperation({ operation_id: crypto.randomUUID(), date, action_type: 'close_stop',
            client_recorded_at: new Date().toISOString(), payload: { stop_id: stop, status: 'delivered' }, created_at: Date.now() });
        }
        done(true);
      });
    JS
    page.refresh
    assert_text "Sin confirmar (2)"
    assert_button "Con resultado 2"
    click_button "Cliente sin ubicación"
    click_button "Cerrar parada"
    within "dialog[open]" do
      assert_field "Cobrado ($)"
      page.execute_script <<~JS
        const select = document.querySelector('[data-driver-pwa-target="statusInput"]');
        select.value = 'partially_delivered';
        select.dispatchEvent(new Event('change', { bubbles: true }));
      JS
      assert_field "Bultos pendientes"
      click_button "Cancelar"
    end
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente pendiente"
    assert_text "Sin confirmar (2)"
    if ENV["PWA_NETWORK_GATE_URL"].present?
      Net::HTTP.get_response(URI("#{ENV.fetch('PWA_NETWORK_GATE_URL')}/online"))
    end
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 40
    assert_equal "delivered", previous_stop.reload.status
    assert_equal "delivered", today_stop.reload.status
    statuses = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        const dates = ['#{yesterday.iso8601}', '#{Date.current.iso8601}'];
        done(await Promise.all(dates.map(async date => (await OfflineDB.loadSnapshot(date)).routes.flatMap(route => route.stops).filter(stop => [#{previous_stop.id}, #{today_stop.id}].includes(stop.id)).map(stop => [stop.status, !!stop.pending_sync]))));
      });
    JS
    assert_equal [ [ [ "delivered", false ] ], [ [ "delivered", false ] ] ], statuses
  ensure
    Net::HTTP.get_response(URI("#{ENV.fetch('PWA_NETWORK_GATE_URL')}/online")) if ENV["PWA_NETWORK_GATE_URL"].present?
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "mapa muestra la vuelta y conserva en el listado visitas sin coordenadas" do
    click_button "Ver mapa"
    assert_selector ".maplibregl-map", wait: 20
    assert_selector ".rh-pin.is-route", count: 2, wait: 20
    assert_selector ".rh-pin.is-attended", count: 1
    assert_selector ".rh-pin.is-route:not(.is-attended)", text: "1"
    assert_text "Cliente sin ubicación"
    find('select[aria-label="Seleccionar vuelta"]').select "Vuelta 2"
    assert_selector ".rh-pin.is-route", count: 1, wait: 20
    click_button "Ocultar mapa"
    assert_no_selector ".maplibregl-map"
  end
end
