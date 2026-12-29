require "application_system_test_case"

class DriverRevisitsTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Repasos móvil")
    @company = Company.create!(name: "Agua móvil", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    @driver = @company.users.create!(name: "Chofer", email_address: "driver-revisits@test.com", password: "password123", role: "driver")
    customer = @company.customers.create!(name: "Cliente repaso", street: "Mitre", locality: locality,
      latitude: -34.6037, longitude: -58.3816, location_status: "confirmed", water_account_opening_known: true)
    other = @company.customers.create!(name: "Cliente siguiente", street: "Belgrano", locality: locality,
      latitude: -34.604, longitude: -58.382, location_status: "confirmed", water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "in_progress")
    @stop = @company.stops.create!(customer: customer, delivery_route: @route, scheduled_date: Date.current,
      position: 1, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    @company.stops.create!(customer: other, delivery_route: @route, scheduled_date: Date.current,
      position: 2, water_unit_price_20l: 1000, water_unit_price_12l: 600)
    page.driver.browser.manage.window.resize_to(375, 840)
    visit login_path
    fill_in "email_address", with: @driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "Cliente repaso"
  end

  test "pospone y muestra el repaso en lista y mapa sin marcar la visita como realizada" do
    find(".driver-stop[data-stop-id='#{@stop.id}']").click
    within "[data-driver-detail-backdrop]" do
      click_button "Volver más tarde"
    end
    assert_text "1 repaso"
    page.document.synchronize(20) do
      raise Capybara::ElementNotFound unless @stop.reload.postponement_count == 1
    end
    assert_equal "pending", @stop.reload.status
    assert_equal 1, @stop.postponement_count
    assert_equal 3, @stop.position
    click_button "↻ 1 repaso"
    assert_selector ".driver-stop", count: 1
    assert_text "Volver más tarde"
    find('.driver-nav[data-section="map"]').click
    if has_text?("El mapa no está disponible", wait: 5)
      assert_selector ".driver-stop", count: 1
    else
      assert_selector ".driver-map-pin.is-revisit", wait: 15
      assert_no_selector ".driver-map-pin.is-revisit.is-done"
    end
    find('.driver-nav[data-section="stops"]').click
    @stop.update!(status: "no_purchase", completed_at: Time.current, closed_by: @driver)
    find(".driver-sync").click
    assert_button "↻ 0 repasos", wait: 15
    click_button "↻ 0 repasos"
    assert_text "Cliente siguiente"
  end

  test "guarda motivo y horario sin conexión y conserva la visita pendiente al volver" do
    page.driver.browser.manage.window.resize_to(320, 640)
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    find(".driver-stop[data-stop-id='#{@stop.id}']").click
    within "[data-driver-detail-backdrop]" do
      find(".driver-revisit-options summary").click
      find("[data-revisit-reason]").set("Comercio cerrado")
      page.execute_script("document.querySelector('[data-revisit-time]').value = '16:30'")
      click_button "Guardar repaso"
    end
    assert_text "1 repaso"
    assert_equal "pending", @stop.reload.status
    page.refresh
    assert_text "Volver más tarde · 16:30"
    find('button[aria-label="Día anterior"]').click
    find('button[aria-label="Día siguiente"]').click
    assert_text "Volver más tarde · 16:30"
    find(".driver-stop[data-stop-id='#{@stop.id}']").click
    within "[data-driver-detail-backdrop]" do
      assert_button "Registrar venta", disabled: false
      click_button "Volver más tarde"
    end
    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    assert_text "Al día", wait: 30
    assert_equal 2, @stop.reload.postponement_count
    assert @company.sync_operations.where(action: "postpone_stop", status: "applied")
      .any? { |operation| operation.payload["reason"] == "Comercio cerrado" && operation.payload["suggested_time"] == "16:30" }
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "avisa los repasos pendientes antes de finalizar" do
    page.driver.browser.manage.window.resize_to(390, 844)
    find(".driver-stop[data-stop-id='#{@stop.id}']").click
    within "[data-driver-detail-backdrop]" do
      click_button "Volver más tarde"
    end
    click_button "Finalizar ruta"
    assert_text "Quedan 2 visitas pendientes, incluidas 1 para repasar"
    assert_equal "in_progress", @route.reload.status
  end

  test "recorrido confirmado sigue visible después de recargar" do
    @route.stops.each { |stop| stop.update!(status: "no_purchase", completed_at: Time.current, closed_by: @driver) }
    @route.update!(status: "completed", completed_at: Time.current)
    page.refresh

    assert_text "Recorrido finalizado"
    assert_text "2 visitas resueltas"
    assert_text "Recorrido confirmado por el servidor"
  end

  test "cierre local del recorrido mantiene aviso de sincronización al recargar" do
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0)
    @route.stops.each do |stop|
      find(".driver-stop[data-stop-id='#{stop.id}']").click
      within "[data-driver-detail-backdrop]" do
        click_button "No necesitaba agua"
      end
      within "dialog[open]" do
        click_button "Confirmar sin compra"
      end
    end
    assert_text "Recorrido completado en el teléfono"
    assert_text "registros sin sincronizar o revisar"
    page.refresh
    assert_text "Recorrido completado en el teléfono"
    assert_equal "in_progress", @route.reload.status
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1)
  end

  test "sin WebGL vuelve automáticamente a la lista" do
    page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      const original = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function(type, ...args) {
        return type.startsWith('webgl') ? null : original.call(this, type, ...args);
      };
    JS
    page.refresh
    find('.driver-nav[data-section="map"]').click

    assert_text "El mapa no está disponible"
    assert_selector ".driver-stop", count: 2
    assert_button "Finalizar ruta"
  end

  test "un repaso rechazado no bloquea el cierre de una visita válida" do
    operation_id = SecureRandom.uuid
    page.evaluate_async_script <<~JS, @stop.id, operation_id, Date.current.iso8601
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.enqueueOperation({ operation_id: arguments[1], action_type: 'postpone_stop',
          date: arguments[2], client_recorded_at: new Date().toISOString(),
          payload: { stop_id: arguments[0], suggested_time: '99:99' }, created_at: Date.now() });
        window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa').syncNow();
        done();
      });
    JS
    assert_text "Atención (1)", wait: 20
    assert_equal "rejected", @company.sync_operations.find_by!(operation_id: operation_id).status
    assert_equal "pending", @stop.reload.status
    find(".driver-stop[data-stop-id='#{@stop.id}']").click
    within "[data-driver-detail-backdrop]" do
      assert_button "Registrar venta", disabled: false
      assert_no_button "Revisar cierre"
    end
  end
end
