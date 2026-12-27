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
    assert_current_path driver_today_path
    assert_selector "[data-driver-stop-groups]"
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

  test "muestra la jornada completa, busca y alterna visitas realizadas" do
    assert_text "1 de 4 con resultado"
    assert_no_text "Cliente atendido"
    assert_selector ".driver-route-group", count: 2
    check "Ver realizadas"
    assert_text "Cliente atendido"
    assert_text "Cliente sin ubicación"
    fill_in "Buscar cliente o domicilio", with: "Sarmiento"
    assert_text "Cliente sin ubicación"
    assert_no_text "Cliente atendido"
    fill_in "Buscar cliente o domicilio", with: ""
    find("button[data-stop-id]", text: "Cliente pendiente", match: :first).click
    assert_button "Cerrar parada"
    page.save_screenshot(Rails.root.join("tmp", "driver-stop-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
    click_button "Volver"
    click_button "Incidencias"
    assert_text "No tenés incidencias"
    click_button "Lista"
    assert_selector 'button[data-section="stops"][aria-pressed="true"]'
    assert_no_selector 'select[aria-label="Seleccionar vuelta"]'
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
  end

  test "consulta otra fecha, conserva la sección y deshabilita cierres futuros" do
    tomorrow = Date.current + 1
    route = @route.company.delivery_routes.create!(scheduled_date: tomorrow, driver: @route.driver, status: "published")
    @route.company.stops.create!(customer: @route.stops.first.customer, delivery_route: route, scheduled_date: tomorrow)
    click_button "Mapa"
    assert_selector 'button[data-section="map"][aria-pressed="true"]'
    find('button[aria-label="Día siguiente"]').click
    assert_selector 'button[data-section="map"][aria-pressed="true"]'
    click_button "Lista"
    find("button[data-stop-id]", text: "Cliente pendiente", match: :first).click
    assert_text "Solo consulta"
    assert_button "Solo consulta", disabled: true
    assert_no_button "Iniciar ruta"
    assert_selector 'button[data-section="stops"][aria-pressed="true"]'
    click_button "Volver"
    find('button[aria-label="Día siguiente"]').click
    assert_text "No tenés rutas publicadas para esta fecha"
    click_button "Hoy"
    find("button[data-stop-id]", text: "Cliente pendiente", match: :first).click
    assert_button "Cerrar parada"
  end

  test "permite consultar resultados de una fecha anterior" do
    yesterday = Date.current - 1
    route = @route.company.delivery_routes.create!(scheduled_date: yesterday, driver: @route.driver, status: "completed")
    stop = @route.company.stops.create!(customer: @route.stops.first.customer, delivery_route: route, scheduled_date: yesterday)
    stop.update_columns(status: "delivered")
    find('button[aria-label="Día anterior"]').click
    assert_text "Cliente pendiente"
    find("button[data-stop-id]", text: "Cliente pendiente", match: :first).click
    assert_button "Cierre registrado", disabled: true
    assert_no_button "Iniciar ruta"
  end

  test "selecciona una fecha desde el calendario" do
    date = (Date.current + 3).iso8601
    assert_equal "auto", page.evaluate_script("getComputedStyle(document.querySelector('[data-driver-pwa-target=dateInput]')).pointerEvents")
    find(".driver-date-calendar").click
    assert_selector '[role="dialog"][aria-label="Selector de fecha"]'
    find(".driver-date-calendar").click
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
    find("button[data-stop-id]", text: "Cliente pendiente", match: :first).click
    assert_button "Solo consulta", disabled: true
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "una hoja abierta deja de permitir cierres al cruzar medianoche en la zona de la empresa" do
    browser = page.driver.browser
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    page.execute_script("window.dispatchEvent(new Event('offline'))")
    find("button[data-stop-id]", text: "Cliente pendiente", match: :first).click
    assert_button "Cerrar parada"
    page.execute_script <<~JS
      Date.now = () => Date.parse('#{(Date.current + 1).iso8601}T02:30:00Z');
      const root = document.querySelector('[data-controller="driver-pwa"]');
      window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa').refreshOperationalState();
    JS
    assert_button "Cerrar parada"
    click_button "Cerrar parada"
    page.execute_script <<~JS
      Date.now = () => Date.parse('#{(Date.current + 1).iso8601}T00:01:00-03:00');
    JS
    within "dialog[open]" do
      click_button "Guardar cierre"
      click_button "Cancelar"
    end
    count = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listOperations()).length));
    JS
    assert_equal 0, count
    page.execute_script <<~JS
      const root = document.querySelector('[data-controller="driver-pwa"]');
      window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa').refreshOperationalState();
    JS
    assert_button "Solo consulta", disabled: true
    assert_text "Conectate para validar la jornada"
    assert_no_button "Cerrar parada"
    valid = page.evaluate_script <<~JS
      (() => {
        const root = document.querySelector('[data-controller="driver-pwa"]');
        const controller = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa');
        controller.serverClock = { time: Date.parse('#{(Date.current + 1).iso8601}T00:01:00-03:00'), monotonic: performance.now() };
        Date.now = () => Date.parse('#{Date.current.iso8601}T12:00:00-03:00');
        return controller.isOperationalDate();
      })()
    JS
    assert_not valid
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "al reabrir sin conexión una hoja de ayer no habilita cierres ni pierde pendientes" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      navigator.serviceWorker.ready.then(() => navigator.serviceWorker.controller ? done(true) :
        navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true }));
    JS
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        const context = JSON.parse(localStorage.getItem('rutahoy:offline-context'));
        const snapshot = await OfflineDB.loadSnapshot('#{Date.current.iso8601}');
        snapshot.date = '#{(Date.current - 1).iso8601}';
        snapshot.operational_date = snapshot.date;
        await OfflineDB.saveSnapshot(snapshot.date, snapshot);
        await OfflineDB.enqueueOperation({ operation_id: crypto.randomUUID(), date: snapshot.date, action_type: 'start_route',
          payload: { delivery_route_id: #{@route.id} }, created_at: Date.now() });
        context.date = snapshot.date; context.operationalDate = snapshot.date;
        localStorage.setItem('rutahoy:offline-context', JSON.stringify(context));
        done(true);
      });
    JS
    Net::HTTP.get_response(URI("#{ENV.fetch('PWA_NETWORK_GATE_URL')}/offline")) if ENV["PWA_NETWORK_GATE_URL"].present?
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    # CDP no corta la red del service worker; reabrimos el shell que guardó en Cache Storage.
    shell = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      caches.match('/repartidor/offline').then(async response => done(response && await response.text()));
    JS
    assert shell.present?
    page.execute_script("document.open(); document.write(arguments[0]); document.close()", shell)
    assert_selector '[data-offline-shell="true"]', visible: :all
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      Promise.all([import('@hotwired/stimulus'), import('@hotwired/stimulus-loading')]).then(([stimulus, loading]) => {
        window.Stimulus?.stop();
        window.Stimulus = stimulus.Application.start();
        loading.eagerLoadControllersFrom('controllers', window.Stimulus);
        done(true);
      });
    JS
    assert_text "Sin confirmar (1)"
    find("button[data-stop-id]", text: "Cliente pendiente", match: :first).click
    assert_button "Solo consulta", disabled: true
    count = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listOperations()).length));
    JS
    assert_equal 1, count
  ensure
    Net::HTTP.get_response(URI("#{ENV.fetch('PWA_NETWORK_GATE_URL')}/online")) if ENV["PWA_NETWORK_GATE_URL"].present?
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "un rechazo de una parada confirmada no permite reintentar el cierre" do
    stop = @route.stops.find_by!(status: "delivered")
    browser = page.driver.browser
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.enqueueOperation({ operation_id: crypto.randomUUID(), date: '#{Date.current.iso8601}',
          action_type: 'close_stop', sync_state: 'rejected', error_message: 'Ya estaba cerrado', payload: { stop_id: #{stop.id} } });
        const root = document.querySelector('[data-controller="driver-pwa"]');
        const controller = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa');
        await controller.loadRoutes(); await controller.updatePendingBadge(); done(true);
      });
    JS
    check "Ver realizadas"
    click_button "Cliente atendido"
    assert_button "Cierre registrado", disabled: true
    assert_no_button "Reintentar cierre"
    click_button "Volver"
    click_button "Incidencias"
    assert_text "Ya estaba cerrado"
    find('button[aria-label="Día siguiente"]').click
    assert_text "Ya estaba cerrado"
    assert_text "Cierre rechazado"
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "un fallo al consultar conciliaciones no bloquea operaciones nuevas" do
    result = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        const root = document.querySelector('[data-controller="driver-pwa"]');
        const controller = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa');
        await OfflineDB.enqueueOperation({ operation_id: crypto.randomUUID(), date: '#{Date.current.iso8601}',
          action_type: 'start_route', payload: { delivery_route_id: #{@route.id} }, created_at: Date.now() });
        const originalFetch = window.fetch.bind(window);
        window.fetch = (url, options) => String(url).includes('/resoluciones') ? Promise.resolve({ status: 503, ok: false }) : originalFetch(url, options);
        await controller.syncNow();
        window.fetch = originalFetch;
        done((await OfflineDB.listOperations()).length);
      }).catch(error => done(String(error)));
    JS
    assert_equal 0, result
    assert_equal "in_progress", @route.reload.status
  end

  test "las conciliaciones quedan en historial sin alertas pendientes" do
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.saveResolutions([{ operation_id: crypto.randomUUID(), date: '#{Date.current.iso8601}',
          resolved_at: new Date().toISOString(), customer_name: 'Cliente conciliado', error_message: 'Duplicado',
          resolution_reason: 'Ya registrado' }]);
        const controller = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa');
        await controller.updatePendingBadge();
        done(true);
      });
    JS
    click_button "Incidencias"
    assert_text "No tenés incidencias pendientes"
    assert_no_text "Cliente conciliado"
    assert_selector ".driver-incident-count[hidden]", visible: :all
    find("summary", text: "Historial de incidencias").click
    assert_text "Cliente conciliado"
    assert_text "Ya registrado"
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
    check "Ver realizadas"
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
    click_button "Volver"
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

  test "mapa muestra todas las rutas y conserva en Lista visitas sin coordenadas" do
    click_button "Mapa"
    assert_selector ".maplibregl-map", wait: 20
    page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const root = document.querySelector('[data-controller="driver-pwa"]');
      const map = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa').map;
      const started = performance.now();
      const wait = () => {
        if (map?.isStyleLoaded() && map.areTilesLoaded()) done(true);
        else if (performance.now() - started < 5000) setTimeout(wait, 100);
        else done(false);
      };
      wait();
    JS
    page.save_screenshot(Rails.root.join("tmp", "driver-map-mobile.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
    assert_selector ".driver-map-pin", count: 3, wait: 20
    assert_selector ".driver-map-pin.is-done", count: 1
    assert_text "1 visita sin ubicación disponible en Lista"
    find(".driver-map-pin", match: :first).click
    assert_button "Ver visita"
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 640, deviceScaleFactor: 1, mobile: true)
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    assert page.evaluate_script("document.querySelector('.driver-map-card').getBoundingClientRect().bottom <= document.querySelector('nav[aria-label=\"Navegación del repartidor\"]').getBoundingClientRect().top")
    assert page.evaluate_async_script(<<~JS)
      const done = arguments[arguments.length - 1];
      const started = performance.now();
      const check = () => {
        const cardTop = document.querySelector('.driver-map-card').getBoundingClientRect().top;
        const visible = Array.from(document.querySelectorAll('.driver-map-pin')).every(pin => pin.getBoundingClientRect().bottom <= cardTop);
        if (visible || performance.now() - started > 3000) done(visible);
        else setTimeout(check, 50);
      };
      check();
    JS
    page.save_screenshot(Rails.root.join("tmp", "driver-map-small.png")) if ENV["RUTAHOY_MOBILE_SCREENSHOT"]
    click_button "Lista"
    assert_text "Cliente sin ubicación"
    assert_no_selector ".maplibregl-map"
  end

  test "cincuenta visitas conservan mapa, selección y búsqueda al sincronizar" do
    locality = @route.stops.first.customer.locality
    46.times do |index|
      customer = @route.company.customers.create!(name: "Visita extra #{index + 1}", street: "Mitre",
        locality: locality, latitude: -34.62 - index * 0.0001, longitude: -58.42 - index * 0.0001)
      @route.company.stops.create!(customer: customer, delivery_route: @route, scheduled_date: Date.current, position: index + 4)
    end
    page.refresh
    assert_text "1 de 50 con resultado"
    [ [ 320, 640 ], [ 375, 840 ], [ 390, 844 ] ].each do |width, height|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: height, deviceScaleFactor: 1, mobile: true)
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth"), "Desborde a #{width} × #{height}"
    end
    click_button "Mapa"
    assert_selector ".driver-map-pin", count: 49, visible: :all
    assert_selector ".driver-map-pin", minimum: 1
    find("button[aria-label='Visita siguiente']").click
    centered = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const controller = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa');
      setTimeout(() => {
        const stop = controller.mapStops.find(({ stop }) => stop.id === controller.selectedStopId).stop;
        const center = controller.map.getCenter();
        done(Math.abs(center.lng - Number(stop.longitude)) < 0.0001 && Math.abs(center.lat - Number(stop.latitude)) < 0.0001);
      }, 400);
    JS
    assert centered
    state = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const root = document.querySelector('[data-controller="driver-pwa"]');
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, 'driver-pwa');
      controller.map.jumpTo({ center: [-58.45, -34.65], zoom: 14 });
      const map = controller.map, gps = controller.geolocateControl, selected = controller.selectedStopId;
      controller.syncNow().then(() => done({ sameMap: controller.map === map, sameGps: controller.geolocateControl === gps,
        selected: controller.selectedStopId === selected, zoom: controller.map.getZoom(), lng: controller.map.getCenter().lng }));
    JS
    assert state["sameMap"] && state["sameGps"] && state["selected"], state.inspect
    assert_in_delta 14, state["zoom"], 0.01
    assert_in_delta(-58.45, state["lng"], 0.0001)
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    assert_selector ".maplibregl-map"
    find("button[aria-label='Visita siguiente']").click
    assert_button "Ver visita"
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    click_button "Lista"
    fill_in "Buscar cliente o domicilio", with: "Visita extra 40"
    assert_selector "button.driver-stop", count: 1
    focused = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const controller = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa');
      const input = document.querySelector('[aria-label="Buscar nombre o domicilio"]');
      input.focus();
      controller.syncNow().then(() => done(document.activeElement === input && input.value === 'Visita extra 40'));
    JS
    assert focused
    find("button.driver-stop", text: "Visita extra 40").click
    click_button "Cerrar parada"
    within "dialog[open]" do
      fill_in "Observaciones", with: "Conservar borrador"
      page.execute_script <<~JS
        const files = new DataTransfer();
        files.items.add(new File(['%PDF-1.4 prueba'], 'evidencia.pdf', { type: 'application/pdf' }));
        document.querySelector('[data-driver-pwa-target=attachmentsInput]').files = files.files;
      JS
    end
    preserved = page.evaluate_async_script <<~JS
      const done = arguments[arguments.length - 1];
      const controller = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa');
      controller.syncNow().then(() => done({ open: controller.closeDialogTarget.open,
        notes: controller.driverNotesTarget.value, files: controller.attachmentsInputTarget.files.length }));
    JS
    assert_equal({ "open" => true, "notes" => "Conservar borrador", "files" => 1 }, preserved)
    click_button "Cancelar"
    click_button "Volver"
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    assert_text "Sin conexión"
    find("button.driver-stop", text: "Visita extra 40").click
    assert_text "Visita extra 40"
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end
end
