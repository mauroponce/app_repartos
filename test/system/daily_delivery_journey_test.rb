require "application_system_test_case"
require "tempfile"

class DailyDeliveryJourneyTest < ApplicationSystemTestCase
  setup do
    @date = Date.current
    locality = Locality.create!(georef_id: "system-#{SecureRandom.hex(5)}", province_code: "AR-B",
      province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Distribuidora Ficticia", province_name: "Buenos Aires",
      depot_latitude: -34.75, depot_longitude: -58.4)
    @admin = @company.users.create!(name: "Admin Prueba", email_address: "admin-#{SecureRandom.hex(5)}@example.test",
      password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Repartidor Prueba", email_address: "driver-#{SecureRandom.hex(5)}@example.test",
      password: "password123", role: "driver")
    @vehicle = @company.vehicles.create!(name: "Furgón Prueba", vehicle_type: "van", status: "active")
    @customer = @company.customers.create!(name: "Almacén Ficticio", external_code: "CF-001",
      street: "Mitre", street_number: "100", locality: locality,
      latitude: -34.74, longitude: -58.41, location_status: "confirmed")
  end

  teardown do
    @csv&.close!
  end

  test "administración revisa una entrega importada, la asigna y publica" do
    sign_in(@admin)
    import_delivery

    visit admin_planning_path(date: @date)
    assert_text "1 entregas importadas"
    click_button "Armar rutas (1)"
    wait_for { @company.delivery_routes.for_date(@date).exists? }
    route = @company.delivery_routes.for_date(@date).first!
    assert_equal @driver, route.driver
    assert_equal route, @company.deliveries.first.stop.delivery_route

    visit admin_planning_path(date: @date, tab: "driver", route_id: route.id)
    if @company.use_vehicles?
      choose_option("#delivery_route_vehicle_id", @vehicle.display_name)
      click_button "Guardar asignación"
      wait_for { route.reload.vehicle_id == @vehicle.id }
    end
    visit admin_planning_path(date: @date)
    click_button "Publicar rutas (1)"
    wait_for { route.reload.status == "published" }
    assert_equal "published", route.reload.status
    assert_text "Se publicaron 1 ruta(s)"
  end

  test "repartidor consulta la hoja y cierra la visita con cobranza" do
    route, stop = published_visit
    sign_in(@driver)
    assert_current_path driver_today_path
    assert_text @customer.name
    open_driver_visit @customer.name
    assert_text "Remito RF-001"
    click_button "Volver"
    click_button "Iniciar ruta"
    wait_for { route.reload.status == "in_progress" }
    assert_equal "in_progress", route.reload.status

    open_driver_visit @customer.name
    click_button "Cerrar parada"
    within "dialog" do
      amount = find("[data-driver-pwa-target='collectedAmount']", visible: :all)
      click_button "Cobré todo"
      assert_equal 1250, amount.value.to_d.to_i
      choose_option("[data-driver-pwa-target='paymentMethod']", "Efectivo")
      click_button "Guardar cierre"
    end
    assert_no_selector "dialog[open]"
    assert_text "1 de 1 con resultado"
    check "Ver realizadas"
    open_driver_visit @customer.name
    assert_text "Cierre registrado"
    wait_for { stop.reload.status == "delivered" }
    assert_equal "delivered", stop.reload.status
    assert_equal BigDecimal("1250"), stop.collected_amount
    assert_equal 1, @company.sync_operations.where(action: "close_stop").count
  end

  test "cierre sin conectividad queda en cola y se sincroniza al volver la señal" do
    _route, stop = published_visit
    sign_in(@driver)
    assert_text @customer.name
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0,
      downloadThroughput: 0, uploadThroughput: 0)
    assert_text "Sin conexión"

    open_driver_visit @customer.name
    click_button "Cerrar parada"
    within "dialog" do
      click_button "Cobré todo"
      choose_option("[data-driver-pwa-target='paymentMethod']", "Efectivo")
      click_button "Guardar cierre"
    end
    assert_text "Sin confirmar"
    assert_equal "pending", stop.reload.status

    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0,
      downloadThroughput: 500_000, uploadThroughput: 500_000)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    wait_for { stop.reload.status == "delivered" }
    assert_equal BigDecimal("1250"), stop.collected_amount
    assert_equal 1, @company.sync_operations.where(action: "close_stop").count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0,
      downloadThroughput: 500_000, uploadThroughput: 500_000)
  end

  test "entrega parcial offline crea incidencia y administración elige el remito pendiente" do
    _route, stop = published_visit
    delivered = @company.deliveries.first!
    pending = @company.deliveries.create!(customer: @customer, stop: stop, external_code: "EF-002",
      remito_number: "RF-002", scheduled_date: @date, packages_count: 1, amount_to_collect: 500)
    sign_in(@driver)
    open_driver_visit @customer.name
    assert_text "RF-002"
    click_button "Volver"
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.emulateNetworkConditions", offline: true, latency: 0,
      downloadThroughput: 0, uploadThroughput: 0)
    assert_text "Sin conexión"

    open_driver_visit @customer.name
    click_button "Cerrar parada"
    within "dialog" do
      choose_option("[data-driver-pwa-target='statusInput']", "Entrega parcial")
      find("[data-driver-pwa-target='pendingPackages']", visible: :all).fill_in with: "1"
      find("[data-driver-pwa-target='pendingMerchandise']", visible: :all).fill_in with: "Faltó RF-002"
      find("[data-driver-pwa-target='collectedAmount']", visible: :all).fill_in with: "700"
      choose_option("[data-driver-pwa-target='paymentMethod']", "Efectivo")
      find("[data-driver-pwa-target='driverNotes']", visible: :all).fill_in with: "Se entregó RF-001"
      click_button "Guardar cierre"
    end
    assert_text "Sin confirmar"
    assert_equal "pending", stop.reload.status

    browser.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0,
      downloadThroughput: 500_000, uploadThroughput: 500_000)
    page.execute_script("window.dispatchEvent(new Event('online'))")
    wait_for { stop.reload.status == "partially_delivered" }
    incident = @company.incidents.find_by!(stop: stop, outcome: "partial")
    assert_equal "open", incident.status
    assert_equal BigDecimal("700"), stop.collected_amount
    assert_equal "cash", stop.payment_method
    assert_equal 1, incident.pending_packages_count
    assert_equal 1, @company.stops.count
    assert_equal 1, delivered.delivery_attempts.count
    assert_equal 1, pending.delivery_attempts.count

    page.driver.browser.manage.delete_all_cookies
    sign_in(@admin)
    visit admin_incidents_path(open_id: incident.id)
    within "turbo-frame#drawer" do
      assert_text "Faltó RF-002"
      click_link "Reprogramar / Reasignar entrega"
      assert_text "RF-001"
      assert_text "RF-002"
      check "delivery_ids[]", option: pending.id.to_s
      click_button "Confirmar reintento"
    end
    wait_for { incident.reload.rescheduled_stop.present? }
    assert_equal [ pending.id ], incident.rescheduled_stop.deliveries.pluck(:id)
    assert_equal 1, delivered.reload.delivery_attempts.count
    assert_equal 2, pending.reload.delivery_attempts.count
  ensure
    browser&.execute_cdp("Network.emulateNetworkConditions", offline: false, latency: 0,
      downloadThroughput: 500_000, uploadThroughput: 500_000)
  end

  test "incidencia y reintento conservan la visita anterior; administración exporta ambos resultados" do
    _route, original = published_visit
    sign_in(@admin)
    visit admin_incidents_path
    click_link "Reportar"
    within "turbo-frame#drawer" do
      assert_selector "[data-incident-form-target='stopSelect']", visible: :all
      choose_option("[data-incident-form-target='stopSelect']", /#{@customer.name}/)
      choose_option("[data-incident-form-target='outcomeSelect']", "No realizada")
      choose_option("[data-incident-form-target='causeSelect']", "Local cerrado")
      fill_in "incident_notes", with: "Persiana cerrada"
      click_button "Registrar incidencia"
    end
    wait_for { @company.incidents.exists? }
    incident = @company.incidents.last!
    assert_text "Persiana cerrada"
    assert_equal "not_delivered", original.reload.status

    visit admin_incidents_path(open_id: incident.id)
    within "turbo-frame#drawer" do
      click_link "Reprogramar / Reasignar entrega"
      assert_selector "input[name='target_date'][value='#{(@date + 1.day).iso8601}']", visible: :all
      click_button "Confirmar reintento"
    end
    wait_for { incident.reload.rescheduled_stop.present? }
    retry_stop = incident.reload.rescheduled_stop
    assert retry_stop
    assert_equal @date + 1.day, retry_stop.scheduled_date
    assert_equal "rescheduled", original.reload.status
    assert_equal @date + 1.day, original.rescheduled_to_date
    assert_equal 2, @company.deliveries.first.delivery_attempts.count

    visit admin_deliveries_path(date: @date + 1.day)
    assert_text "RF-001"
    assert_link "Exportar visitas y cobros CSV"
    csv = page.evaluate_async_script(<<~JS, export_admin_deliveries_path(from: @date, to: @date + 1.day, view: "visits"))
      const done = arguments[arguments.length - 1]
      fetch(arguments[0]).then(response => response.text()).then(done)
    JS
    assert_includes csv, "RF-001"
    assert_includes csv, @customer.external_code
  end

  private

  def sign_in(user)
    visit login_path
    fill_in "email_address", with: user.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path(user.role == "admin" ? admin_planning_path : driver_today_path)
  end

  def import_delivery
    @csv = Tempfile.new([ "entregas-ficticias", ".csv" ])
    @csv.write("Código entrega;Código cliente;Número remito;Fecha entrega;Bultos;Importe a cobrar\nEF-001;CF-001;RF-001;#{@date.strftime('%d/%m/%Y')};2;1250,00\n")
    @csv.flush
    visit new_admin_delivery_import_path
    attach_file "file", @csv.path
    click_button "Revisar planilla"
    assert_text "RF-001"
    assert_text "1 válidas"
    click_button "Confirmar importación"
    wait_for { @company.deliveries.count == 1 }
    assert_equal 1, @company.deliveries.count
  end

  def published_visit
    route = @company.delivery_routes.create!(scheduled_date: @date, driver: @driver, vehicle: @vehicle,
      status: "published", published_at: Time.current)
    stop = @company.stops.create!(customer: @customer, scheduled_date: @date, delivery_route: route,
      position: 1, packages_count: 2, amount_to_collect: 1250)
    @company.deliveries.create!(customer: @customer, stop: stop, external_code: "EF-001",
      remito_number: "RF-001", scheduled_date: @date, packages_count: 2, amount_to_collect: 1250)
    [ route, stop ]
  end

  def wait_for
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    until yield
      raise "La operación no se sincronizó" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.05
    end
  end

  def choose_option(selector, label)
    select = find(selector, visible: :all)
    option = select.find("option", text: label, visible: :all)
    page.execute_script(<<~JS, select, option[:value])
      arguments[0].value = arguments[1]
      arguments[0].dispatchEvent(new Event("change", { bubbles: true }))
    JS
  end
end
